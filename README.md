# Matrix Saver

A 3D falling green code screensaver for the Mac, and now for Linux and Windows too.

**Install it:** [Mac](#mac) · [Linux and Raspberry Pi](#linux) · [Windows](#windows)

![Matrix Saver flying through the rain](preview.gif)

I made Matrix Saver for the Mac, and only for the Mac. Then I shared it on Reddit, and people started asking
for a Linux version.

So I built one, called **CodeRain**, with help from Claude, Anthropic's AI assistant. My Linux
experience is mostly on servers, in the terminal. I don't use the desktop much, and I don't have the right machines
to test it properly. If you do, [I'd love your help](#help-wanted).

Then people asked for Windows. So now there is a Windows version too.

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

## Mac

Needs macOS 11 or later (Apple silicon or Intel).

### Install

Paste this into Terminal:

```
curl -fsSL https://raw.githubusercontent.com/hmimthiaz/osx-matrix-saver/main/install.sh | bash
```

[The script](install.sh) downloads the latest release, checks it against a known checksum and installs it
for the current user. Then choose
**Matrix Saver** in System Settings, under Screen Saver. If it isn't listed, or still shows an older
version, quit and reopen System Settings.

The release is not notarised by Apple. macOS blocks such files when a browser downloads them, but not
when `curl` does, so only run this if you trust it. Otherwise, build it from source.

### Update

Run the install line again:

```
curl -fsSL https://raw.githubusercontent.com/hmimthiaz/osx-matrix-saver/main/install.sh | bash
```

If System Settings still shows the older version, quit and reopen it. If you built it from source, run `git pull`
and then `./build.sh install` instead.

### Download by hand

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

### Build from source

1. Install Apple's Command Line Tools, if you don't have them. Full Xcode is not needed. You need version 15 or later, which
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

To compile without installing:

```
./build.sh build
```

This creates `build/Matrix Saver.saver`, which runs on both Apple silicon and Intel.

### Uninstall

```
rm -rf ~/Library/"Screen Savers/Matrix Saver.saver"
```

If you built it from source, `./build.sh uninstall` does the same, and `./build.sh clean` deletes the
build folder.

### Troubleshooting

If the screen is black, look for errors from the screensaver:

```
log show --last 5m --predicate 'eventMessage CONTAINS "MatrixSaver"'
```

If macOS says a downloaded copy can't be opened or checked, follow step 2 under
[Download by hand](#download-by-hand).

## Linux

The Linux version is called **CodeRain**. It has the same rain and surprises as the Mac version, and is
made to fill every display. It is a test version, so please
[report any problems](https://github.com/hmimthiaz/osx-matrix-saver/issues).

It needs Ubuntu 22.04, Debian 12 or 64-bit Raspberry Pi OS 12, or anything later than those. It also needs OpenGL
ES 3.0, which a Raspberry Pi 3 or older does not have.

1. Download the file for your computer:

   | Computer | File |
   | --- | --- |
   | PC (Intel or AMD) | [coderain_0.9.0_amd64.deb](https://github.com/hmimthiaz/osx-matrix-saver/releases/download/linux-0.9.0/coderain_0.9.0_amd64.deb) |
   | Raspberry Pi or other ARM computer | [coderain_0.9.0_arm64.deb](https://github.com/hmimthiaz/osx-matrix-saver/releases/download/linux-0.9.0/coderain_0.9.0_arm64.deb) |

2. Install it from a terminal (change the path if you saved it elsewhere). For a PC:

   ```
   sudo apt install ~/Downloads/coderain_0.9.0_amd64.deb
   ```

   For a Raspberry Pi or other ARM computer:

   ```
   sudo apt install ~/Downloads/coderain_0.9.0_arm64.deb
   ```

   A note at the end about "Permission denied" and `_apt` is harmless.

3. Open **CodeRain** from the apps menu. Press a key or move the mouse to close it.

To change the [settings](#settings), open **CodeRain Options** from the apps menu.

### Update on Linux

Download the newer file from the table above and install it the same way. If it starts by itself, log out and in again
afterwards.

### Start by itself

This only works on GNOME, Ubuntu's standard desktop, so far. On a Raspberry Pi,
open CodeRain from the apps menu each time.

In **CodeRain Options**, tick
**Start by itself** and click **OK**. The rain then starts after 2 minutes without input, or as long as
you choose, but not while a video keeps the screen on.

CodeRain never locks the screen. Ubuntu still turns the screen off and locks it as you have set it, which is
after 5 minutes by default. To see the rain for longer, raise that time in Ubuntu's settings.

### Uninstall on Linux

If it starts by itself, turn that off first:

```
coderain --off
sudo apt remove coderain
```

Your options stay in `~/.config/coderain`, in case you install it again.

### What has been tested

It has been tried on Ubuntu 24.04 and 26.04 in virtual machines, and on a Raspberry Pi 5. The installers have
also been checked on clean copies of Ubuntu 22.04 and Debian 13.

[Some things are still untested](#help-wanted). To build it yourself, see [CONTRIBUTING.md](CONTRIBUTING.md#build-the-linux-version).

## Windows

The Windows version is also called **CodeRain**. It has the same rain, surprises and options as the Mac version, and
works as a normal Windows screensaver. It is a test version, so please
[report any problems](https://github.com/hmimthiaz/osx-matrix-saver/issues).

It is made for 64-bit Windows 10 and 11.

1. Download [CodeRain-0.9.0-Setup.exe](https://github.com/hmimthiaz/osx-matrix-saver/releases/download/windows-0.9.0/CodeRain-0.9.0-Setup.exe)
   and open it. It installs for you only, so it does not need an administrator.
2. The installer is not signed, so Windows may warn you about an unknown app. If you trust it, choose **More info**,
   then **Run anyway**.
3. Leave **Use CodeRain as my screensaver** ticked. At the end, it can open the screensaver settings of Windows, where
   you choose how long to wait and whether to sign in again afterwards.

To open those settings later, choose **CodeRain** in the Start menu.

### Update on Windows

Download the newer file from the link above and install it the same way.

### Uninstall on Windows

In the Settings app, go to **Apps**, then **Installed apps**, and uninstall **CodeRain**. It asks whether to remove
your options too. If CodeRain was still your screensaver, you then have none, until you choose another.

### What has been tested on Windows

It has been tried on one PC so far: Windows 11 Pro 25H2, with an Intel Core i7-12700, its built-in UHD 770 graphics and
one display. Windows 10, ARM computers, and NVIDIA and AMD graphics [are still untested](#help-wanted).

## Settings

- **Mac:** in System Settings, go to Screen Saver, choose **Matrix Saver** and click **Options**.
- **Linux:** open **CodeRain Options** from the apps menu.
- **Windows:** open **CodeRain** from the Start menu and click **Settings**.

A live preview shows each change.

<img src="options.png" width="478" alt="The Options panel, with a live preview, sliders and colour choices">

| Setting | What it does |
| --- | --- |
| Character size | Size of the characters at a middle distance. Larger means fewer characters |
| Camera speed | Average speed of the flight. **Still** stops the forward movement |
| Rain speed | How fast the characters fall |
| Colour | Eight ready-made colours, or your own using **Hue** and **Colour strength** |
| Surprises | How often the extras appear: explosions, typed messages, the time and the rare bullet. **Off**, **Sometimes** or **Often**. **Off** also turns off the corridors and streets |
| Greet me by name | Lets some typed messages use your first name. On the Mac and Windows, this can happen while you are away and the screen is locked. Off by default |
| Tell me about new versions | Mac only: checks for a newer version at most once a day, and tells you in Options and in a typed message. To do that it reads [a small file](versions.json) on GitHub, which then sees your IP address, as any website does. Nothing is downloaded or installed. On by default |
| Start by itself | Linux only: how long to wait before the rain starts. See [Start by itself](#start-by-itself) |

## Help wanted

You don't need to write any code. I can't test these myself, so if you have one of them, try CodeRain and
[tell me what happens](https://github.com/hmimthiaz/osx-matrix-saver/issues):

- **Two or more displays:** does the rain fill them all, and does the bullet fly from one to the next?
- **KDE, or any desktop other than GNOME:** does it fill the screen, and close when you move the mouse?
- **A PC with a separate graphics card,** on Linux or Windows: does it look right, and run smoothly?
- **Windows 10, or Windows on an ARM computer:** does it install, and start by itself?

If you do write code, the biggest gap is starting by itself on desktops other than GNOME.
[CONTRIBUTING.md](CONTRIBUTING.md) explains what to put in a report and how to build it.

## How it works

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

## Files

The files and the technical details are in [CONTRIBUTING.md](CONTRIBUTING.md#files).

## Credits

Made by [Imthiaz Rafiq](https://github.com/hmimthiaz) with help from
[Claude](https://claude.com/claude-code), Anthropic's AI assistant.

## Licence

[MIT](LICENSE)
