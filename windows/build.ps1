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
$linux = "ClockDigits", "main", "Rain", "Renderer", "Screen", "SettingsFile", "Shaders", "Updates" | ForEach-Object { "linux\src\$_.swift" }
Invoke-Swift -swift-version 5 -O -wmo -c -module-name CodeRain -I windows\CSystem -Xcc "-I$libraries\include" -I $out `
    @shared @linux windows\src\Missing.swift windows\src\Options.swift windows\src\ScreenSaver.swift -o "$out\coderain.obj"

# The icon, and the name and version that Windows shows. String 1 is a screensaver's name in the settings of Windows.
$version = [regex]::Match((Get-Content linux\src\main.swift -Raw), 'let version = "([\d.]+)"').Groups[1].Value
if (-not $version) { throw "Cannot find the version in linux\src\main.swift" }
@"
1 ICON "windows\\coderain.ico"
STRINGTABLE { 1 "CodeRain" }
1 VERSIONINFO
FILEVERSION $($version -replace '\.', ',')
PRODUCTVERSION $($version -replace '\.', ',')
{
  BLOCK "StringFileInfo" {
    BLOCK "040904b0" {
      VALUE "CompanyName", "Imthiaz Rafiq"
      VALUE "FileDescription", "CodeRain"
      VALUE "FileVersion", "$version"
      VALUE "ProductName", "CodeRain"
      VALUE "ProductVersion", "$version"
    }
  }
  BLOCK "VarFileInfo" { VALUE "Translation", 0x409, 1200 }
}
"@ | Set-Content -Encoding ascii "$out\coderain.rc"
$rc = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\rc.exe" | Select-Object -Last 1
if (-not $rc) { throw "Cannot find rc.exe, which is part of the Windows SDK" }
& $rc /nologo /i . /fo "$out\coderain.res" "$out\coderain.rc"
if ($LASTEXITCODE -ne 0) { throw "rc failed" }

$link = "$out\coderain.obj", "-Xlinker", "$out\coderain.res", "-L", $out, "-L", "$libraries\lib", "-lsimd", "-l$($gles.BaseName)", "-lSDL3", "-luser32", "-lgdi32", "-lcomctl32", "-lshell32",
    "-Xlinker", "/MANIFEST:EMBED", "-Xlinker",   # without this, the options would look like Windows 95
    "/MANIFESTDEPENDENCY:type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'"
Invoke-Swift @link -o "$out\coderain.exe"
# The same program without a console window, which would otherwise flash up with the screensaver.
Invoke-Swift @link -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup -o "$out\coderain.scr"

Copy-Item "$libraries\bin\*.dll" $out
Write-Host "Built $out\coderain.exe and coderain.scr"
