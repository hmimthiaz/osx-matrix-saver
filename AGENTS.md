# Rules for AI assistants

Matrix Saver is a macOS screensaver in Swift and Metal. CodeRain, in `linux/`, is its Linux version, in Swift,
OpenGL ES 3.0 and SDL 3. `windows/` turns it into a Windows screensaver. Read [CONTRIBUTING.md](CONTRIBUTING.md) for the files, the build steps and the scenes.

## The main rule

The Mac version is the design. CodeRain copies its colours, characters, movement, timing and options.

- Take numbers from the Mac code in `src/`. Do not choose your own.
- Do not add effects, colours or options that the Mac version lacks, unless the person asks for them.
- If something cannot match on Linux, stop and ask. Do not pick a replacement.

## Code

- `Flight`, `Shot`, `Structures`, `Glyph`, `Shows` and `Settings` in `src/` are compiled into every version. Keep
  Metal, AppKit and other Apple-only code out of them.
- `src/Shader.swift` and `linux/src/Shaders.swift` do the same work. A change to how one looks needs the same
  change in the other.
- Most of `linux/src/` is compiled into the Windows version too.
- In OpenGL ES, `%` with a negative number has no defined result. Use `wrapped()` in `linux/src/Shaders.swift`.
- Prefer simple code. Leave no dead code. Comments say why, not what.
- CodeRain must never lock the screen, or stop the desktop from locking it.

## Checks

There are no automated tests, so before you say it is done:

- Compile every version you changed: `./build.sh build` on a Mac, and the Docker steps in CONTRIBUTING.md for
  Linux. For Windows, GitHub compiles and checks it. If you changed a shared file, compile them all.
- Look at the result, for example with `coderain --pictures <folder> <scene>`.
- Say what you checked, on which system, and what you could not check.

## Writing

Use UK English and simple words. Update the README and CONTRIBUTING.md when what they describe changes, and
only claim that something works if it has been tested.
