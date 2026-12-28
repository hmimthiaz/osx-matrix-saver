# Installs CodeRain, starts it, and removes it again. It changes the screensaver of whoever runs it, so it is for
# GitHub's machines.
param([string]$Installer, [string]$Pictures)
$ErrorActionPreference = "Stop"
$desktop = "HKCU:\Control Panel\Desktop"
$folder = "$env:LOCALAPPDATA\Programs\CodeRain"
function Get-Setting($name) { (Get-ItemProperty $desktop).$name }
function Invoke-Quietly($program) {
    $result = Start-Process $program -ArgumentList "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART" -Wait -PassThru
    if ($result.ExitCode -ne 0) { throw "$program failed with $($result.ExitCode)" }
}

$wait = Get-Setting "ScreenSaveTimeOut"
$asks = Get-Setting "ScreenSaverIsSecure"
Invoke-Quietly (Resolve-Path $Installer).Path
$chosen = Get-Setting "SCRNSAVE.EXE"
if (-not $chosen -or -not (Test-Path $chosen)) { throw "The screensaver was not chosen: '$chosen'" }
if ((Get-Setting "ScreenSaveActive") -ne "1") { throw "Screensavers are not turned on" }
if (-not (Test-Path "$folder\licences\Swift-license.txt")) { throw "The licences are missing" }
"Installed, and chosen as $chosen"

& "$PSScriptRoot\check.ps1" -Program $chosen -Pictures $Pictures

New-Item -ItemType Directory -Force "$env:APPDATA\coderain" | Out-Null
"{}" | Set-Content "$env:APPDATA\coderain\settings.json"
Invoke-Quietly "$folder\unins000.exe"
for ($i = 0; $i -lt 20 -and (Test-Path $folder); $i++) { Start-Sleep -Milliseconds 500 }   # it finishes from a copy of itself
if (Test-Path $folder) { throw "Files were left behind: $(Get-ChildItem $folder)" }
if (Get-Setting "SCRNSAVE.EXE") { throw "CodeRain is still chosen" }
if (-not (Test-Path "$env:APPDATA\coderain\settings.json")) { throw "The options were removed without asking" }
if ((Get-Setting "ScreenSaveTimeOut") -ne $wait -or (Get-Setting "ScreenSaverIsSecure") -ne $asks) { throw "The wait or the password setting changed" }
"Removed, and no longer chosen"
