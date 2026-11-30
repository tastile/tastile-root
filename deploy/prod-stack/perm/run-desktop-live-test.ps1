# run-desktop-live-test.ps1 — run tastile-desktop's opt-in
# LivePermBackendTests on the Windows host against the perm stack
# (root#155 B3 / desktop#80).
#
# Reads the dedicated owner credentials from the distro's
# .tmp/perm/owner.env (never printed), points the test at the canonical
# https names, and runs `dotnet test` filtered to the live test.
#
# Prereq: windows-client-setup.ps1 has been run once (hosts + CA trust).
#
#   powershell -NoProfile -ExecutionPolicy Bypass -File run-desktop-live-test.ps1
#   ... -DesktopRepo C:\Users\rebui\work\tastile-desktop   # override path

[CmdletBinding()]
param(
    [string]$Distro = 'tastile-perm',
    [string]$OwnerEnvPath = '/root/tastile/tastile-root/.tmp/perm/owner.env',
    [string]$DesktopRepo = 'C:\Users\rebui\work\tastile-desktop'
)

$ErrorActionPreference = 'Stop'

$envText = wsl -d $Distro -e bash -lc "cat $OwnerEnvPath"
$vars = @{}
foreach ($line in ($envText -split "`n")) {
    if ($line -match '^\s*([A-Z_]+)\s*=\s*(.*)$') {
        $vars[$Matches[1]] = $Matches[2].Trim().Trim('"').Trim("'")
    }
}
if (-not $vars['PERM_OWNER_EMAIL'] -or -not $vars['PERM_OWNER_PASSWORD']) {
    throw "could not parse PERM_OWNER_EMAIL/PERM_OWNER_PASSWORD from $OwnerEnvPath"
}

$env:TASTILE_LIVE_WEB_BASE = 'https://app.localhost'
$env:TASTILE_LIVE_API_BASE = 'https://api.localhost'
$env:TASTILE_LIVE_EMAIL = $vars['PERM_OWNER_EMAIL']
$env:TASTILE_LIVE_PASSWORD = $vars['PERM_OWNER_PASSWORD']

Write-Output "live test: web=$env:TASTILE_LIVE_WEB_BASE api=$env:TASTILE_LIVE_API_BASE owner=$env:TASTILE_LIVE_EMAIL"
Set-Location $DesktopRepo
dotnet test tests\TastileDesktop.Tests\TastileDesktop.Tests.csproj `
    --filter 'FullyQualifiedName~LivePermBackendTests' `
    --logger 'console;verbosity=normal'
exit $LASTEXITCODE
