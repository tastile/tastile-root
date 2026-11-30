# windows-client-setup.ps1 — one-time Windows host setup so real clients
# (tastile-desktop, browsers, tastile-cli) reach the perm stack over the
# canonical https://app.localhost / https://api.localhost names with proper
# TLS trust (root#144, root#155 B3).
#
# Run elevated (Administrator) on the Windows host that runs the
# tastile-perm WSL2 distro:
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File windows-client-setup.ps1
#
# What it does (all idempotent):
#   1. Adds `127.0.0.1 app.localhost api.localhost` to the hosts file.
#      WSL2 localhostForwarding already publishes the distro's loopback
#      ports (caddy :443, web :3120, api :31470) on Windows 127.0.0.1.
#   2. Exports the Caddy internal CA root from the running caddy container
#      and imports it into LocalMachine\Root so .NET/browser clients trust
#      https://app.localhost / https://api.localhost without disabling
#      certificate validation.
#   3. (Optional) prints the environment variables tastile-desktop needs;
#      set them per-user with [Environment]::SetEnvironmentVariable or pass
#      -SetDesktopEnv to persist them for the current user.
#
# Prereqs: the perm stack must be up (`perm-host-up.sh` / Task Scheduler
# tasks) so the caddy container exists.

[CmdletBinding()]
param(
    [string]$Distro = 'tastile-perm',
    [string]$CaddyContainer = 'tastile-perm-caddy',
    [switch]$SetDesktopEnv
)

$ErrorActionPreference = 'Stop'

# --- 1. hosts entries -------------------------------------------------------
$hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
$hostsContent = Get-Content $hostsPath -Raw -ErrorAction SilentlyContinue
$missing = @()
foreach ($name in 'app.localhost', 'api.localhost') {
    if ($hostsContent -notmatch "(?m)^\s*127\.0\.0\.1\s+[^\r\n]*\b$([regex]::Escape($name))\b") {
        $missing += $name
    }
}
if ($missing.Count -gt 0) {
    $line = '127.0.0.1 ' + ($missing -join ' ')
    Add-Content -Path $hostsPath -Value "`r`n$line"
    Write-Output "hosts: added '$line'"
} else {
    Write-Output 'hosts: entries already present'
}
ipconfig /flushdns | Out-Null

# --- 2. Caddy internal CA -> Trusted Root ----------------------------------
$certText = wsl -d $Distro -e bash -lc "docker exec $CaddyContainer cat /data/caddy/pki/authorities/local/root.crt" 2>$null
$certBody = if ($certText) { $certText -join "`n" } else { '' }
if ($certBody -notmatch 'BEGIN CERTIFICATE') {
    throw "could not read Caddy root CA from $CaddyContainer in distro $Distro (is the perm stack up?)"
}
$certPath = Join-Path $env:TEMP 'tastile-perm-caddy-root.crt'
[IO.File]::WriteAllText($certPath, ($certText -join "`n") + "`n")

$cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($certPath)
$store = New-Object System.Security.Cryptography.X509Certificates.X509Store('Root', 'LocalMachine')
$store.Open('ReadWrite')
$existing = $store.Certificates | Where-Object { $_.Thumbprint -eq $cert.Thumbprint }
if ($existing) {
    Write-Output "cert: already trusted ($($cert.Subject))"
} else {
    $store.Add($cert)
    Write-Output "cert: imported $($cert.Subject) [$($cert.Thumbprint)]"
}
$store.Close()

# --- 3. verification ---------------------------------------------------------
foreach ($url in 'https://api.localhost/v1/health', 'https://app.localhost/') {
    try {
        $r = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 20
        Write-Output "verify: $url -> $($r.StatusCode)"
    } catch {
        Write-Output "verify: $url -> FAIL $($_.Exception.Message)"
    }
}

# --- 4. desktop env (optional) ----------------------------------------------
$desktopEnv = @{
    TASTILE_WEB_BASE_URL   = 'https://app.localhost'
    TASTILE_API_BASE_URL   = 'https://api.localhost'
    TASTILE_WEB_ACCOUNT_URL = 'https://app.localhost'
}
if ($SetDesktopEnv) {
    foreach ($kv in $desktopEnv.GetEnumerator()) {
        [Environment]::SetEnvironmentVariable($kv.Key, $kv.Value, 'User')
        Write-Output "env: set user $($kv.Key)=$($kv.Value)"
    }
} else {
    Write-Output 'desktop env (re-run with -SetDesktopEnv to persist for current user):'
    foreach ($kv in $desktopEnv.GetEnumerator()) {
        Write-Output "  $($kv.Key)=$($kv.Value)"
    }
}
