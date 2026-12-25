# Matrix Saver

A 3D falling green code screensaver for macOS, written in Swift and Metal.

![Matrix Saver flying through the rain](preview.gif)

## Requirements

- macOS 11 or later (Apple silicon or Intel)
- Apple's Command Line Tools. Full Xcode is not needed.

## Install

1. Install the Command Line Tools, if you don't have them:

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

This creates `build/Matrix Saver.saver`, which runs on both Apple silicon and Intel.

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

## Uninstall

```
./build.sh uninstall   # remove the screensaver
./build.sh clean       # delete the build folder
```

## Files

| File | Purpose |
| --- | --- |
| `build.sh` | Compile, install and uninstall |
| `src/MatrixSaverView.swift` | The screensaver view and the Metal shader |
| `src/Settings.swift` | The settings, with loading and saving |
| `src/SettingsPanel.swift` | The Options panel |
| `src/Info.plist` | Bundle details |

## How it works

- At launch, each character is drawn once into a Metal texture array.
- The columns stand in 3D space and a camera flies slowly through them. When the camera passes
  a column, the column returns in the distance with new characters.
- The rain is thicker in some places than others, so the camera passes through downpours and
  clearings.
- The camera speeds up, slows down and sways along a path that is different on every run.
- The shader (`shader` in `MatrixSaverView.swift`) places every column and works out every pixel
  from the time and a random seed. Each column has two drops with their own speed and trail length.
- The shader is compiled when the screensaver starts, so full Xcode is not needed.
- On macOS 14 and later, the host process can keep running after unlock. The view quits it
  when macOS announces that the screensaver is stopping.

## Troubleshooting

If the screen is black, look for errors from the screensaver:

```
log show --last 5m --predicate 'eventMessage CONTAINS "MatrixSaver"'
```

The compiled screensaver is signed for local use only, so each person should build their own copy.
Sharing a ready-made one would need an Apple Developer ID and notarisation.

## Licence

[MIT](LICENSE)
