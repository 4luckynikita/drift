<p align="center">
  <img src="Resources/AppIcon.png" width="144" height="144" alt="Motionpaper app icon">
</p>

<h1 align="center">Motionpaper</h1>

<p align="center">
  Live wallpapers for macOS.
</p>

<p align="center">
  <a href="https://github.com/4luckynikita/motionpaper/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/4luckynikita/motionpaper/actions/workflows/ci.yml/badge.svg"></a>
  <a href="https://github.com/4luckynikita/motionpaper/releases"><img alt="GitHub release" src="https://img.shields.io/github/v/release/4luckynikita/motionpaper?display_name=tag&sort=semver"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-5b5bd6"></a>
</p>

Motionpaper plays a moving gradient or one of your videos as the desktop wallpaper. It lives in the menu bar, works across multiple displays, and keeps the video silent and out of Now Playing.

It draws in windows just above the desktop, so quitting it leaves your normal wallpaper in place. By default it also sets that wallpaper to a still frame of the Motionpaper one, so the lock screen matches. You can turn that off.

<p align="center">
  <img src="docs/images/motionpaper-library.png" width="960" alt="Motionpaper Library showing the built-in gradients">
</p>

## What it does

There are nine built-in gradients, and you can make your own from one to eight colors with a choice of three movement styles. Videos can be any local MP4, MOV or M4V that macOS can play, including Apple's Aerials once macOS has downloaded them. Each display gets its own crop and zoom, and you can give each display a different wallpaper. Playback pauses when the screens sleep or the Mac locks, and gradients run at 30 fps unless you pick the Maximum energy profile. Nothing leaves your Mac: there are no accounts, uploads or analytics.

## Requirements

macOS 14 Sonoma or later. Release builds are Universal, but the app has mostly been tested on Apple silicon; older Intel GPUs may need the Battery Saver profile for high-resolution video.

## Install

1. Download the newest `.zip` and its `.sha256` file from [Releases](https://github.com/4luckynikita/motionpaper/releases).
2. Check the download:

   ```sh
   shasum -a 256 -c Motionpaper-1.1.0-macOS-universal.zip.sha256
   ```

3. Unzip it and move `Motionpaper.app` to `/Applications`.

The build is ad-hoc signed and not notarized, since the project has no Apple Developer ID. macOS will block it the first time. Go to **System Settings → Privacy & Security** and choose **Open Anyway**. Only do this for a build you downloaded from this repository.

## Using it

Motionpaper opens a welcome window the first time it runs. After that it's in the menu bar, where you can pause, switch wallpapers or open the Library.

In the Library, **New Gradient** starts from a blank canvas or one of the built-ins, and **Import Video** adds a file (or one of Apple's Aerials). You can also drop videos onto the Library. **Set on All Displays** applies a wallpaper everywhere; unlink displays in the Displays view to give each screen its own. Fill/Fit, focal point and zoom are set per display.

<p align="center">
  <img src="docs/images/motionpaper-gradient-studio.png" width="960" alt="Motionpaper gradient editor with a live preview and color controls">
</p>

The gradient editor keeps your changes in a draft until you press **Save**. Each color has a strength and a softness, and **Shuffle Paths** gives the same colors a new motion. More than six colors works but uses noticeably more power on several displays. A gradient's speed is saved with it. The Speed setting in Settings is a separate multiplier for all live wallpapers.

### Energy profiles

- Automatic plays video at its own frame rate and gradients at 30 fps. It pauses when the Mac locks, the screens sleep, or macOS reports serious thermal pressure.
- Battery Saver caps everything at 30 fps and pauses in Low Power Mode.
- Maximum renders up to the display's refresh rate (120 Hz on ProMotion screens) and keeps playing under thermal pressure.

Motionpaper follows the Reduce Motion setting unless you turn that off in Settings.

## Lock screen

On macOS Tahoe the lock screen shows the system wallpaper behind the clock. Motionpaper has three options, from least to most invasive:

- Still wallpaper (on by default). Sets the system wallpaper to a still frame of yours using public API.
- Screen saver: a screen saver plug-in that plays your wallpaper when the Mac is idle, and keeps playing behind the password prompt if the screen saver locks the Mac. Install it from the Lock Screen page, then choose **Motionpaper** under **Other** in **System Settings → Wallpaper → Screen Saver**. See [LOCK_SCREEN.md](docs/LOCK_SCREEN.md).
- Native lock screen (experimental): adds your wallpaper to macOS's own Aerial wallpapers, so the real lock screen animates. This edits private wallpaper files in your user folder. Motionpaper backs them up first, and **Restore** removes only what it added. Tested on macOS 26.5.1 and 26.6.2. When macOS refreshes its Aerial list and drops the entry, Motionpaper notices (it checks once a minute) and adds it back. See [NATIVE_LOCK_SCREEN.md](docs/NATIVE_LOCK_SCREEN.md) for the files involved.

None of these touch passwords or the login process. They can't animate the FileVault unlock screen or the login window after a restart.

## Building

You need Xcode with the macOS 14 SDK or later.

```sh
git clone https://github.com/4luckynikita/motionpaper.git
cd motionpaper
make build
open build/Release/Motionpaper.app
```

`make test` runs the tests, `make lint` checks formatting, `make verify` builds and checks both architectures, and `make release` builds the release zip. You can also open `Package.swift` in Xcode.

## More

- [Architecture](docs/ARCHITECTURE.md)
- [Screen saver](docs/LOCK_SCREEN.md)
- [Native lock screen](docs/NATIVE_LOCK_SCREEN.md)
- [Privacy](docs/PRIVACY.md)
- [Changelog](CHANGELOG.md)
- [Contributing](CONTRIBUTING.md) and [security reports](SECURITY.md)

MIT License.
