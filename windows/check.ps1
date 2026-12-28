# Starts the screensaver the way Windows does, and saves what is on the screen.
param([string]$Program, [string]$Pictures)
$ErrorActionPreference = "Stop"
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$Program = (Resolve-Path $Program).Path
$Pictures = (Resolve-Path $Pictures).Path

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
    [Diagnostics.Process]::Start((New-Object Diagnostics.ProcessStartInfo $Program, $arguments -Property @{ UseShellExecute = $false }))
}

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
