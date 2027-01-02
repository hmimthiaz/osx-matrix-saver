# Helping with Matrix Saver and CodeRain

Thank you! Testing helps as much as code. [Help wanted](README.md#help-wanted) lists what I can't test myself.

## Report a test or a problem

Open an [issue](https://github.com/hmimthiaz/osx-matrix-saver/issues) and tell me:

- Your system and its version, for example Ubuntu 24.04
- On Linux: your desktop (such as GNOME or KDE), and Wayland or X11 if you know
- Your graphics card, and how many displays you have
- What you did, what happened and what you expected
- The version, from `coderain --version` on Linux, or at the bottom of the options on Windows

"It works" is a useful report too.

## Before you change any code

- **The Linux and Windows versions copy the Mac version.** The colours, characters, movement and timing should match it. If
  something can't match, or you have a new idea, open an issue first.
- **Some files are shared.** A change to them changes every version, so check them all, or say which ones you
  couldn't check.
- **Keep each pull request to one thing,** and say what you tested it on.

Using an AI assistant is fine, as I do too. [AGENTS.md](AGENTS.md) has the rules for it.

## Build the Linux version

CodeRain is built inside Docker, so you don't need to install Swift or SDL yourself. On Ubuntu, install Docker
and Git first:

```
sudo apt install docker.io git
```

Then download the code and build it. Leave out `sudo` if your Docker works without it, as on a Mac:

```
git clone https://github.com/hmimthiaz/osx-matrix-saver.git
cd osx-matrix-saver
sudo docker build -t coderain-build --build-arg BASE=swift:6.4-bookworm -f linux/Dockerfile linux
sudo docker run --rm --user "$(id -u):$(id -g)" -v "$PWD":/w -w /w coderain-build ./linux/package.sh
```

The first build needs about 8 GB of disk space, and took about 6 minutes on a virtual PC with Ubuntu 24.04. Later
ones are much quicker. It makes a `.deb` in `build/` for the kind of processor you have. To install it:

```
sudo apt install ./build/coderain_*.deb
```

### Try one scene at a time

Add the name of a scene, and use a window instead of the full screen:

```
coderain --window explosions
```

The scenes include `clock`, `message`, `box`, `ball`, `duel`, `explosions`, `bullet`, `bullets` and `street`. A
wrong name lists them all. `coderain --pictures <folder> <scene>` saves pictures instead, and
`coderain --speed <scene>` measures the speed.

## Build the Windows version

GitHub builds it, tests it and makes the installer, so you don't need a Windows PC to change it.
[windows/README.md](windows/README.md) explains how, and how to build it on your own PC.

## Build the Mac version

See [Build from source](README.md#build-from-source).

## Files

| File | Purpose |
| --- | --- |
| `install.sh` | Download and install the latest release |
| `build.sh` | Compile, install, package and uninstall |
| `src/MatrixSaverView.swift` | The screensaver view: drawing, timing, and starting and stopping |
| `src/Shader.swift` | The Metal shader and the data it shares with the view |
| `src/Flight.swift` | The camera path, explosions and slow motion |
| `src/Shot.swift` | The bullet: its line across the screens, its speed and its timing |
| `src/Structures.swift` | The corridors and city streets: their paths, walls, buildings and floors |
| `src/Glyph.swift` | The size of one character's picture |
| `src/Settings.swift` | The settings, with loading and saving |
| `src/Shows.swift` | The typed messages and the clock |
| `src/SettingsPanel.swift` | The Options panel |
| `src/Updates.swift` | The check for a newer version |
| `versions.json` | The newest version for each system, which every version checks |
| `src/Info.plist` | Bundle details |
| `src/thumbnail.png`, `src/thumbnail@2x.png` | The picture shown in System Settings |
| `linux/` | CodeRain, the Linux version. It shares `Flight.swift`, `Shot.swift`, `Shows.swift`, `Settings.swift`, `Structures.swift` and `Glyph.swift` with the Mac version |
| `linux/src/` | The Linux program: windows, drawing, settings, starting by itself and the check for a newer version |
| `linux/options.py` | The CodeRain Options window |
| `linux/make-glyphs.py` | Draws the characters from the free Noto fonts |
| `linux/build.sh`, `linux/package.sh` | Compile CodeRain, and make the `.deb` |
| `linux/Dockerfile` | The system CodeRain is built in |
| `windows/` | CodeRain for Windows. It uses the same shared files, and most of `linux/src/` |
| `windows/src/` | What only Windows needs: starting as a screensaver, the little preview and the options window |
| `windows/build.ps1`, `windows/installer.iss` | Compile CodeRain, and make the installer |
| `windows/check.ps1`, `windows/check-installer.ps1` | Start CodeRain as Windows does, and test the installer |
| `.github/workflows/windows-test.yml` | Runs all of that on GitHub |

## Technical details

On the Mac:

- At launch, each character is drawn once into a Metal texture array.
- The shader (`shader` in `Shader.swift`) places every column and works out every pixel
  from the time and a random seed. Each column has two drops with their own speed and trail length.
  Only the lit parts of a column are drawn, as the dark parts would cost graphics time too.
- On macOS 14 and later, frames are drawn in step with the display, up to 60 a second. Older
  versions use a 30 frames a second timer.
- The shader is compiled when the screensaver starts, so full Xcode is not needed.
- On macOS 14 and later, the host process can keep running after unlock. The full-screen view
  quits it when macOS announces that the screensaver is stopping, unless it is also showing the
  preview in System Settings. macOS pauses that preview, which then shows a still picture until
  System Settings is reopened.
- When frames stop reaching the screen, such as when the preview is covered, it draws only about
  twice a second until they are seen again.

On Linux, OpenGL ES does the drawing instead of Metal. The characters come from the free Noto fonts, so
they look slightly different. Windows uses the same drawing code, and ANGLE translates it to Direct3D.

## Releases

For the Mac, to make a zip for a release, run `./build.sh package`. After publishing that zip, copy the version and checksum it prints into `install.sh`, or the one-line install stays on the old version.

For Linux and Windows, the version is in `linux/src/main.swift`. `./linux/package.sh` makes the `.deb` files, and GitHub
makes the Windows installer. After publishing them, change the version in the download links and commands in the README.

Last, for every system, change its number in `versions.json`, which tells people about the release. Write all three
numbers, as in `2.2.0`, or the check ignores it. Released copies read that file on `main` and link to the **Mac**,
**Linux** and **Windows** headings in the README, so don't move or rename any of them.
