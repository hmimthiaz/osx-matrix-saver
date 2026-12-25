# Matrix Saver

A 3D falling green code screensaver for macOS, written in Swift and Metal.

![Preview](preview.png)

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

## Customise

Edit `config.sh`, then run `./build.sh install` again.

| Setting | What it does |
| --- | --- |
| `CELL_WIDTH` | Character size in points at a middle distance. Bigger means larger, fewer characters |
| `FLY_SPEED` | Average camera speed. `0` stops the forward movement, `2.0` is twice as fast |
| `SPEED` | How fast the characters fall. `0.5` is slow, `2.0` is fast |
| `TRAIL` | Trail colour as red, green and blue, each from 0 to 1. Try `"1.00, 0.60, 0.10"` for amber |

## Uninstall

```
./build.sh uninstall   # remove the screensaver
./build.sh clean       # delete the build folder
```

## Files

| File | Purpose |
| --- | --- |
| `config.sh` | Character size, camera speed, falling speed and trail colour |
| `build.sh` | Compile, install and uninstall |
| `src/MatrixSaverView.swift` | The screensaver view and the Metal shader |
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
- `build.sh` turns `config.sh` into `build/Config.swift`, which is compiled with the view.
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
