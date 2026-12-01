# wsl-keepalive-watchdog.ps1 — restart WSL keepalive sessions that were
# lost to a WSL VM/distro restart (root#206).
#
# Background: WSL2 powers off a distro shortly after its last `wsl` client
# session ends, even while systemd services (GitHub Actions runners,
# docker) keep running inside it. The keepalive sessions are held by
# scheduled tasks that only trigger at user logon, so any WSL restart
# while Windows stays logged on silently kills every runner and the
# tastile-perm stack until someone notices.
#
# This watchdog runs every few minutes via Task Scheduler. For each
# managed distro it checks the Scheduled Task State of the keepalive
# task: if the task is not Running, a keepalive session is missing and
# the task is started again. When a distro is fully Stopped, its bring-up
# task is started as well (for tastile-perm that is TastilePermUp).
#
# Install (from an elevated or user PowerShell on the Windows host):
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File wsl-keepalive-watchdog.ps1 -Install
#
# The script lives next to perm-keepalive.sh in this repository; copy it
# to a stable path (e.g. C:\ProgramData\Tastile\) before installing.

[CmdletBinding()]
param(
  [switch]$Install
)

$ErrorActionPreference = 'Continue'

# distro -> keepalive task that holds a persistent `wsl` session, and an
# optional bring-up task to run first when the distro is Stopped.
$Managed = @(
  @{
    Distro        = 'Ubuntu'
    KeepAliveTask = 'WSL Ubuntu KeepAlive'
    UpTask        = $null
  },
  @{
    Distro        = 'tastile-perm'
    KeepAliveTask = 'TastilePermanentBackend'
    UpTask        = 'TastilePermUp'
  }
)

function Get-WslStates {
  # wsl.exe -l -v output is UTF-16 with a header line; parse defensively.
  $states = @{}
  $raw = & wsl.exe -l -v 2>$null
  foreach ($line in $raw) {
    if ($line -match '^\s*\*?\s*(\S+)\s+(Running|Stopped)\s') {
      $states[$Matches[1]] = $Matches[2]
    }
  }
  return $states
}

function Start-TaskSafe([string]$Name) {
  try {
    Start-ScheduledTask -TaskName $Name -ErrorAction Stop
    Write-Output "watchdog: started task '$Name'"
  } catch {
    Write-Output "watchdog: failed to start task '$Name': $($_.Exception.Message)"
  }
}

# All managed tasks must be LogonType=S4U so they survive console/RDP
# logoff (root#206). Without an explicit principal,
# Register-ScheduledTask can create an Interactive task that silently
# stops holding `wsl` sessions at logoff — a latent outage. The account
# must be the Windows user that owns the WSL distros (e.g. rebui), not
# a Linux user inside the distro (e.g. basic).
function Get-S4UPrincipal {
  New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" `
    -LogonType S4U -RunLevel Highest
}

if ($Install) {
  # The installing account becomes the S4U principal for every task this
  # script registers. WSL distros are per Windows user, so that account
  # MUST be the one that owns the managed distros — otherwise the
  # watchdog sees an empty distro list and silently skips every
  # keepalive. Fail fast when the distros are not visible here.
  $visible = @(& wsl.exe -l -q 2>$null | ForEach-Object { $_.Trim() })
  foreach ($entry in $Managed) {
    if ($visible -notcontains $entry.Distro) {
      Write-Output ("watchdog: distro '{0}' not visible to {1}\{2}; " +
        'run -Install as the Windows account that owns the WSL distros' -f `
        $entry.Distro, $env:USERDOMAIN, $env:USERNAME)
      exit 1
    }
  }
  $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $PSCommandPath)
  $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
    -RepetitionInterval (New-TimeSpan -Minutes 5)
  Register-ScheduledTask -TaskName 'TastileWslKeepAliveWatchdog' `
    -Action $action -Trigger $trigger -Principal (Get-S4UPrincipal) `
    -Description `
    'Restarts WSL keepalive sessions lost to WSL VM/distro restarts (root#206).' `
    -Force | Out-Null
  Write-Output "watchdog: installed 'TastileWslKeepAliveWatchdog' (every 5 min)"
  # Re-registering does not replace an already-running instance: the old
  # instance keeps its previous logon type until restarted. -Install is
  # an operator action (never run from inside the task itself), so it is
  # safe to recycle the instance here.
  $task = Get-ScheduledTask -TaskName 'TastileWslKeepAliveWatchdog'
  if ($task.State -eq 'Running') {
    Stop-ScheduledTask -TaskName 'TastileWslKeepAliveWatchdog'
    Start-ScheduledTask -TaskName 'TastileWslKeepAliveWatchdog'
    Write-Output "watchdog: restarted 'TastileWslKeepAliveWatchdog' so the S4U instance takes over"
  }
  exit 0
}

$states = Get-WslStates
foreach ($entry in $Managed) {
  $distro = $entry.Distro
  if (-not $states.ContainsKey($distro)) { continue }

  $kaTask = Get-ScheduledTask -TaskName $entry.KeepAliveTask -ErrorAction SilentlyContinue
  if (-not $kaTask) {
    Write-Output "watchdog: task '$($entry.KeepAliveTask)' not found; skipping '$distro'"
    continue
  }

  if ($states[$distro] -eq 'Stopped') {
    if ($entry.UpTask) { Start-TaskSafe $entry.UpTask }
    Start-TaskSafe $entry.KeepAliveTask
    continue
  }

  if ($kaTask.State -ne 'Running') {
    Start-TaskSafe $entry.KeepAliveTask
  }
}

# Windows-side self-hosted runners (powershell-gate-contract etc.) are
# plain foreground processes started by C:\actions-runner-*\start-runner.ps1.
# They must run under a Scheduled Task: children of a short-lived task or
# ssh session are killed when the parent exits. For each runner dir the
# watchdog ensures a dedicated task exists and is Running; the task's
# State mirrors the listener lifetime, so a dead listener is restarted on
# the next tick.
$WindowsRunners = @(
  @{ Dir = 'C:\actions-runner-core';    Task = 'GHActionsRunner-Core' },
  @{ Dir = 'C:\actions-runner-root';    Task = 'GHActionsRunner-Root' },
  @{ Dir = 'C:\actions-runner-desktop'; Task = 'GHActionsRunner-Desktop' }
)
$listeners = @(Get-CimInstance Win32_Process -Filter "Name='Runner.Listener.exe'" -ErrorAction SilentlyContinue)
foreach ($r in $WindowsRunners) {
  $starter = Join-Path $r.Dir 'start-runner.ps1'
  if (-not (Test-Path $starter)) { continue }

  $task = Get-ScheduledTask -TaskName $r.Task -ErrorAction SilentlyContinue
  if (-not $task) {
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument (
      '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $starter)
    $logon = New-ScheduledTaskTrigger -AtLogOn
    Register-ScheduledTask -TaskName $r.Task -Action $action -Trigger $logon `
      -Principal (Get-S4UPrincipal) `
      -Description "GitHub Actions self-hosted runner ($($r.Dir))" -Force | Out-Null
    $task = Get-ScheduledTask -TaskName $r.Task
    Write-Output "watchdog: registered task '$($r.Task)'"
  }

  $alive = $listeners | Where-Object { $_.CommandLine -like "*$($r.Dir)\runner*" }
  if (-not $alive -and $task.State -ne 'Running') {
    Start-TaskSafe $r.Task
  }
}
