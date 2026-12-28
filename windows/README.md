# The Windows version, in progress

This is not ready for general use. The drawing code works on one Windows PC with Intel UHD 770 graphics, where it
drew more than 500 frames a second at 1920 x 1080. No other graphics card has been tried yet.

`coderain.scr` is the screensaver, with its own options window. Both are being tested. `installer.iss`
makes an unsigned installer with Inno Setup.

It compiles the shared files in `src/` and most of `linux/src/`. ANGLE translates OpenGL ES to Direct3D.

GitHub builds it on every push to the `windows-test` branch, with `.github/workflows/windows-test.yml`. The finished
installer is called `CodeRain-installer`, at the bottom of the run's page. `CodeRain-test` has the same files without
an installer. The steps below are only for building it on your own PC.

## Set up the PC, once

1. Turn on Developer Mode in the Windows settings.
2. In PowerShell, install Microsoft's C++ tools and Swift, using the commands from
   [swift.org](https://www.swift.org/install/windows/). These downloads are large:

   ```
   winget install --id Microsoft.VisualStudio.2022.Community --exact --force --custom "--add Microsoft.VisualStudio.Component.Windows11SDK.22621 --add Microsoft.VisualStudio.Component.VC.Tools.x86.x64 --add Microsoft.VisualStudio.Component.VC.Tools.ARM64" --source winget
   winget install --id Swift.Toolchain -e --source winget
   ```

3. Open a new PowerShell window, and check that `swiftc --version` and `git --version` work.
4. Build SDL 3 and ANGLE. ANGLE is big, so this can take a while. On an ARM PC, use `arm64-windows`:

   ```
   git clone https://github.com/microsoft/vcpkg.git $env:USERPROFILE\vcpkg
   & $env:USERPROFILE\vcpkg\bootstrap-vcpkg.bat
   & $env:USERPROFILE\vcpkg\vcpkg.exe install sdl3 angle --triplet x64-windows
   ```

## Build

Get this branch, then copy `glyphs.pgm`, the picture of all the characters, into `build\windows`. The Linux build
makes it, in `build/linux`.

```
git clone -b windows-test https://github.com/hmimthiaz/osx-matrix-saver.git
cd osx-matrix-saver
mkdir build\windows
powershell -ExecutionPolicy Bypass -File windows\build.ps1
```

## Check

```
.\build\windows\coderain.exe --window
.\build\windows\coderain.exe --window street
mkdir pictures
.\build\windows\coderain.exe --pictures pictures street
.\build\windows\coderain.exe --speed
```

- `--speed` names the graphics chip. The name should include ANGLE and Direct3D.
- The rain should look the same as on the Mac: colours, characters, glow and movement.
- Try a corridor, the street, the clock, a message, an explosion and a bullet.
- Write down the Windows version, the graphics card and the speeds.

`windows\check.ps1` starts the screensaver with `/p`, `/s` and `/c`, as Windows does, and GitHub runs it after every build.
To try it yourself, right-click `coderain.scr` and choose Install.
