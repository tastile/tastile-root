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

if ($Install) {
  $action = New-ScheduledTaskAction -Execute 'powershell.exe' `
    -Argument ('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}"' -f $PSCommandPath)
  $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) `
    -RepetitionInterval (New-TimeSpan -Minutes 5)
  Register-ScheduledTask -TaskName 'TastileWslKeepAliveWatchdog' `
    -Action $action -Trigger $trigger -Description `
    'Restarts WSL keepalive sessions lost to WSL VM/distro restarts (root#206).' `
    -Force | Out-Null
  Write-Output "watchdog: installed 'TastileWslKeepAliveWatchdog' (every 5 min)"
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
# plain foreground processes started by C:\actions-runner-*\start-runner.ps1;
# nothing restarts them after they die. Check each runner dir for a live
# Runner.Listener and relaunch when missing.
$RunnerDirs = @('C:\actions-runner-core', 'C:\actions-runner-root', 'C:\actions-runner-desktop')
$listeners = @(Get-CimInstance Win32_Process -Filter "Name='Runner.Listener.exe'" -ErrorAction SilentlyContinue)
foreach ($dir in $RunnerDirs) {
  $marker = "$dir\runner"
  $alive = $listeners | Where-Object { $_.CommandLine -like "*$marker*" }
  if ($alive) { continue }
  $starter = Join-Path $dir 'start-runner.ps1'
  if (-not (Test-Path $starter)) { continue }
  Start-Process -FilePath 'powershell.exe' -WindowStyle Hidden -ArgumentList @(
    '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $starter)
  Write-Output "watchdog: started runner '$dir'"
}
