# Starts the screensaver the way Windows does, and saves what is on the screen.
param([string]$Program, [string]$Pictures)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$Program = (Resolve-Path $Program).Path
$Pictures = (Resolve-Path $Pictures).Path

$folder = Join-Path ([IO.Path]::GetTempPath()) "coderain-check-$PID"
New-Item -ItemType Directory $folder | Out-Null
Add-Type -Namespace Check -Name Native -MemberDefinition @"
[DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr window, int id);
[DllImport("user32.dll")] public static extern IntPtr SendMessageW(IntPtr window, uint message, IntPtr w, IntPtr l);
"@

function Save-Screen($name) {
    $bounds = [Windows.Forms.SystemInformation]::VirtualScreen
    $picture = New-Object Drawing.Bitmap $bounds.Width, $bounds.Height
    [Drawing.Graphics]::FromImage($picture).CopyFromScreen($bounds.Location, [Drawing.Point]::Empty, $bounds.Size)
    $picture.Save("$Pictures\$name.png")
}

function Wait-WithWindows($seconds) {   # keeps our own window answering
    $end = (Get-Date).AddSeconds($seconds)
    while ((Get-Date) -lt $end) { [Windows.Forms.Application]::DoEvents(); Start-Sleep -Milliseconds 20 }
}

# Directly, as opening a .scr file through the shell always shows it full screen.
function Start-Saver($arguments) {
    $start = New-Object Diagnostics.ProcessStartInfo $Program, $arguments -Property @{ UseShellExecute = $false }
    $start.Environment["APPDATA"] = $folder   # leaves the real settings alone
    [Diagnostics.Process]::Start($start)
}

if ((Get-Item $Program).VersionInfo.FileDescription -ne "CodeRain") { throw "The program does not say its name" }
[Drawing.Icon]::ExtractAssociatedIcon($Program).ToBitmap().Save("$Pictures\icon.png")

# The size of the little screen in the settings of Windows.
$form = New-Object Windows.Forms.Form -Property @{ ClientSize = "152,112"; StartPosition = "CenterScreen"; TopMost = $true }
$form.Show()
$preview = Start-Saver "/p $($form.Handle)"
Wait-WithWindows 8
Save-Screen "preview"
if ($preview.HasExited) { throw "The preview stopped by itself with $($preview.ExitCode)" }
$form.Close()
Wait-WithWindows 3
if (-not $preview.HasExited) { $preview.Kill(); throw "The preview stayed after its window closed" }
"The preview starts, and stops with its window"

$saver = Start-Saver "/s"
Wait-WithWindows 8
Save-Screen "full-screen"
if ($saver.HasExited) { throw "The screensaver stopped by itself with $($saver.ExitCode)" }
[Windows.Forms.SendKeys]::SendWait(" ")
Wait-WithWindows 3
if (-not $saver.HasExited) { $saver.Kill(); throw "The screensaver stayed after a key was pressed" }
"The screensaver starts, and stops with a key"

$updates = "$folder\coderain\updates.json"
if (-not (Test-Path $updates)) { throw "The screensaver did not check for a newer version" }
$newest = (Get-Content $updates -Raw | ConvertFrom-Json).newest
if ($newest -notmatch "^\d+\.\d+\.\d+$") { throw "The check for a newer version got no answer" }
"The newest version online is $newest"
# Pretends there is a newer one, so that the options show their note.
@{ newest = "99.0.0"; checked = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds() } | ConvertTo-Json | Set-Content -Encoding ascii $updates

$options = Start-Saver "/c"
Wait-WithWindows 8
Save-Screen "options"
if ($options.HasExited) { throw "The options stopped by themselves with $($options.ExitCode)" }
$options.Refresh()
foreach ($id in 125, 132, 144, 1) {   # Red, Often, Tell me about new versions and OK, as numbered in Options.swift
    $button = [Check.Native]::GetDlgItem($options.MainWindowHandle, $id)
    if ($button -eq [IntPtr]::Zero) { throw "The options have no control $id" }
    [Check.Native]::SendMessageW($button, 0xF5, [IntPtr]::Zero, [IntPtr]::Zero) | Out-Null   # a click
    Wait-WithWindows 1
    if ($id -eq 144) { Save-Screen "options-changed" }
}
Wait-WithWindows 2
if (-not $options.HasExited) { $options.Kill(); throw "The options stayed after OK" }
$saved = Get-Content "$folder\coderain\settings.json" -Raw | ConvertFrom-Json
if ($saved.surprises -ne "often" -or $saved.hue -ne 0 -or $saved.announcesUpdates) { throw "The options were not saved: $saved" }
"The options open, and save what was chosen"
Remove-Item -Recurse $folder
