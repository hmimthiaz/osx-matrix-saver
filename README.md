# Matrix Saver

A 3D falling green code screensaver for macOS, written in Swift and Metal.

![Matrix Saver flying through the rain](preview.gif)

Now and then, something else turns up in the rain:

| | |
| --- | --- |
| <img src="screenshots/box.png" width="440" alt="A box made of green characters, turning in the rain"> | <img src="screenshots/ball.png" width="440" alt="A ball made of golden characters, turning in the rain"> |
| A box, about to explode | A golden ball, about to do the same |
| <img src="screenshots/clock.png" width="440" alt="The time in large digits made of falling characters"> | <img src="screenshots/message.png" width="440" alt="A line of green text typed on a black screen"> |
| The time | A typed message |
| <img src="screenshots/corridor.png" width="440" alt="A curved corridor with walls and a floor of green characters"> | <img src="screenshots/tunnel.png" width="440" alt="A round tunnel of green characters, bending out of sight"> |
| A corridor that bends out of sight | A tunnel |
| <img src="screenshots/city.png" width="440" alt="A street between buildings made of green characters, with a bridge overhead"> | <img src="screenshots/bullet.png" width="440" alt="A golden bullet about to hit a box of green characters, leaving a gap in the rain"> |
| A city street, different every time | A slow-motion bullet, about to hit a box |

## Requirements

- macOS 11 or later (Apple silicon or Intel)
- To build it yourself: Apple's Command Line Tools. Full Xcode is not needed.

## Install

Paste this into Terminal:

```
curl -fsSL https://raw.githubusercontent.com/hmimthiaz/osx-matrix-saver/main/install.sh | bash
```

[The script](install.sh) downloads the latest release, checks it against a known checksum and installs it
for the current user. Then choose
**Matrix Saver** in System Settings, under Screen Saver. If it isn't listed, or still shows an older
version, quit and reopen System Settings. To update later, run the same line again.

The release is not notarised by Apple. macOS blocks such files when a browser downloads them, but not
when `curl` does, so only run this if you trust it. Otherwise, build it from source.

## Download by hand

1. Download the zip from the [latest release](https://github.com/hmimthiaz/osx-matrix-saver/releases/latest)
   and double-click it to unpack `Matrix Saver.saver`.
2. The download is not notarised by Apple, so macOS blocks it by default. If you trust it, allow it
   by running this in Terminal (change the path if you unpacked it elsewhere):

   ```
   xattr -dr com.apple.quarantine ~/Downloads/"Matrix Saver.saver"
   ```

3. Double-click `Matrix Saver.saver` to install it, then choose **Matrix Saver** in System Settings,
   under Screen Saver.

If you would rather not bypass that check, build it from source instead.

## Build from source

1. Install the Command Line Tools, if you don't have them. You need version 15 or later, which
   includes the macOS 14 SDK:

   ```
   xcode-select --install
   ```

2. Download the code, compile it and install it for the current user:

   ```
   git clone https://github.com/hmimthiaz/osx-matrix-saver.git
   cd osx-matrix-saver
   ./build.sh install
   ```

3. Open System Settings, go to Screen Saver and choose **Matrix Saver**. If it isn't listed, or
   still shows an older version, quit and reopen System Settings.

To update later, run `git pull` and then `./build.sh install` again.

## Compile without installing

```
./build.sh build
```

This creates `build/Matrix Saver.saver`, which runs on both Apple silicon and Intel. To make a zip
for a release, run `./build.sh package`. After publishing that zip, copy the version and checksum it
prints into `install.sh`, or the one-line install stays on the old version.

## Settings

In System Settings, go to Screen Saver, choose **Matrix Saver** and click **Options**. A live preview
shows each change, and nothing needs compiling again.

<img src="options.png" width="478" alt="The Options panel, with a live preview, sliders and colour choices">

| Setting | What it does |
| --- | --- |
| Character size | Size of the characters at a middle distance. Larger means fewer characters |
| Camera speed | Average speed of the flight. **Still** stops the forward movement |
| Rain speed | How fast the characters fall |
| Colour | Eight ready-made colours, or your own using **Hue** and **Colour strength** |
| Surprises | How often the extras appear: explosions, typed messages, the time and the rare bullet. **Off**, **Sometimes** or **Often**. **Off** also turns off the corridors and streets |
| Greet me by name | Lets some typed messages use your first name, even while the screen is locked. Off by default |

## Uninstall

```
rm -rf ~/Library/"Screen Savers/Matrix Saver.saver"
```

If you built it from source, `./build.sh uninstall` does the same, and `./build.sh clean` deletes the
build folder.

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
| `src/Info.plist` | Bundle details |
| `src/thumbnail.png`, `src/thumbnail@2x.png` | The picture shown in System Settings |
| `linux/` | CodeRain, a Linux version that is not released yet. It draws everything the Mac version does, on every display. `package.sh` makes a `.deb` for Ubuntu 22.04 or Debian 12 and later. `coderain --options` opens the options, which need GTK 4. `coderain --on` makes it start by itself on GNOME when the computer has been left alone for 2 minutes, or as long as the options say. It shares `Flight.swift`, `Shot.swift`, `Shows.swift`, `Settings.swift`, `Structures.swift` and `Glyph.swift` |

## How it works

- At launch, each character is drawn once into a Metal texture array.
- The columns stand in 3D space and a camera flies slowly through them. When the camera passes
  a column, the column returns in the distance with new characters.
- The rain is thicker in some places than others, so the camera passes through downpours and
  clearings.
- About one column in 30 is an agent, which is always gold.
- Now and then a surprise appears ahead, turns and explodes: a box in the rain colour for Neo, a
  golden ball for Agent Smith, or sometimes both at once.
- When Smith explodes, the columns around him turn gold for a few seconds.
- Some explosions trigger slow motion: everything almost stops while the camera swings around them.
- Every 10 minutes or so, time almost stops and a bullet crosses the screen, shattering the rain in
  its way. Its side, angle and speed are random, and faster ones hit harder. When screens stand side
  by side, one bullet crosses them all. About one in three hits something
  on its way: a box, a ball or the time.
- Once in a while the rain cuts out and a line from the film types itself. It only uses your first
  name if you turn on **Greet me by name**.
- Once in a while characters fall into place to show the time, then crumble away.
- Now and then the rain ahead lines up into a corridor: a bend, a run of hills, a tunnel or a line
  of doorways. Each one is built around the camera's own path, so the camera always flies through
  the middle. Some follow a random path that is different every time.
- Other times it becomes a city street, which is never the same twice: its bends, skyline,
  buildings, footbridges and archways are all chosen at random before it comes into view.
- The camera speeds up, slows down and leans into gentle turns along a winding path that is
  different on every run. Characters are flat, so every column turns to face it.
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

## Troubleshooting

If the screen is black, look for errors from the screensaver:

```
log show --last 5m --predicate 'eventMessage CONTAINS "MatrixSaver"'
```

If macOS says a downloaded copy can't be opened or checked, follow step 2 under
[Download by hand](#download-by-hand).

## Credits

Made by [Imthiaz Rafiq](https://github.com/hmimthiaz) with help from
[Claude](https://claude.com/claude-code), Anthropic's AI assistant.

## Licence

[MIT](LICENSE)
