# Matrix Saver

A 3D falling green code screensaver for macOS, written in Swift and Metal.

![Preview](preview.png)

## Requirements

- macOS 11 or later (Apple silicon or Intel)
- Apple's Command Line Tools: `xcode-select --install`

## Commands

```
./build.sh install     # compile and install for the current user
./build.sh build       # compile only, into build/
./build.sh uninstall   # remove it
./build.sh clean       # delete build/
```

After installing, choose **Matrix Saver** in System Settings, under Screen Saver.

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

The build is signed for local use only. Sharing it with other people would need an Apple
Developer ID and notarisation.
