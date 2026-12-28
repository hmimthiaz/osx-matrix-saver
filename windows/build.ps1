# Builds the Windows version into build\windows. See windows\README.md for what has to be installed first.
param(
    [string]$Vcpkg = "$env:USERPROFILE\vcpkg",
    [string]$Triplet = $(if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64-windows" } else { "x64-windows" })
)
$ErrorActionPreference = "Stop"
Set-Location "$PSScriptRoot\.."

$libraries = "$Vcpkg\installed\$Triplet"
$out = "build\windows"
if (-not (Test-Path "$libraries\include\SDL3\SDL.h")) { throw "SDL 3 is not in $libraries" }
$gles = Get-ChildItem "$libraries\lib" -Filter "*GLESv2.lib" | Select-Object -First 1
if (-not $gles) { throw "ANGLE is not in $libraries" }
if (-not (Test-Path "$out\glyphs.pgm")) { throw "Copy glyphs.pgm into $out first" }

# Swift's own linker, as Git also has a program called link, which can be found before Microsoft's.
function Invoke-Swift {
    & swiftc -use-ld=lld @args
    if ($LASTEXITCODE -ne 0) { throw "swiftc failed" }
}

Invoke-Swift -swift-version 5 -O -wmo -parse-as-library -module-name simd `
    -emit-module -emit-module-path "$out\simd.swiftmodule" -emit-library -static linux\simd\simd.swift -o "$out\simd.lib"

$shared = "Flight", "Shot", "Structures", "Glyph", "Shows", "Settings" | ForEach-Object { "src\$_.swift" }
$linux = "ClockDigits", "main", "Rain", "Renderer", "Screen", "SettingsFile", "Shaders" | ForEach-Object { "linux\src\$_.swift" }
Invoke-Swift -swift-version 5 -O -wmo -c -module-name CodeRain -I windows\CSystem -Xcc "-I$libraries\include" -I $out `
    @shared @linux windows\src\Missing.swift windows\src\Options.swift windows\src\ScreenSaver.swift -o "$out\coderain.obj"
$link = "$out\coderain.obj", "-L", $out, "-L", "$libraries\lib", "-lsimd", "-l$($gles.BaseName)", "-lSDL3", "-luser32", "-lgdi32", "-lcomctl32", "-lshell32",
    "-Xlinker", "/MANIFEST:EMBED", "-Xlinker",   # without this, the options would look like Windows 95
    "/MANIFESTDEPENDENCY:type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'"
Invoke-Swift @link -o "$out\coderain.exe"
# The same program without a console window, which would otherwise flash up with the screensaver.
Invoke-Swift @link -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup -o "$out\coderain.scr"

Copy-Item "$libraries\bin\*.dll" $out
Write-Host "Built $out\coderain.exe and coderain.scr"
