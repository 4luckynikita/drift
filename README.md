<p align="center">
  <img src="Resources/AppIcon.png" width="144" height="144" alt="Motionpaper app icon">
</p>

<h1 align="center">Motionpaper</h1>

<p align="center">
  A fluid, native live-wallpaper app for macOS.
</p>

<p align="center">
  <a href="https://github.com/4luckynikita/motionpaper/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/4luckynikita/motionpaper/actions/workflows/ci.yml/badge.svg"></a>
  <a href="https://github.com/4luckynikita/motionpaper/releases"><img alt="GitHub release" src="https://img.shields.io/github/v/release/4luckynikita/motionpaper?display_name=tag&sort=semver"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-5b5bd6"></a>
</p>

Motionpaper turns a built-in scene, custom gradient, or local video into a silent, continuously looping desktop wallpaper. It is designed for the details that make a wallpaper utility disappear into the Mac: independent framing on every display, synchronized playback, click-through desktop windows, sensible power behavior, and no surprise appearance in Control Center's **Now Playing** panel.

By default, the configured macOS wallpaper stays untouched underneath Motionpaper. Quit the app and the ordinary desktop returns immediately. An explicitly enabled, Tahoe-only native Lock Screen experiment is the exception: it temporarily registers a prepared copy of the selected item with the current user's private Aerial wallpaper store, with backups and guarded restoration.

<p align="center">
  <img src="docs/images/motionpaper-library.png" width="960" alt="Motionpaper Library showing built-in live wallpapers and playback status">
</p>

## Highlights

- **Native and efficient.** AVFoundation decoding—hardware-accelerated where the codec and Mac support it—and Core Image feed Metal-backed renderers; the same video shown on multiple displays shares one source pipeline.
- **A real gradient studio.** Start blank or customize any of nine built-in presets, then pick colors and a movement style (Drift, Orbit, or Wander) and fine-tune strength, spread, motion, tempo, and a repeatable motion seed with an exact live preview.
- **Correct on every display.** Each screen gets its own aspect-fill, fit, and focal-point transform. Motionpaper never stretches one giant canvas across the display arrangement.
- **Silent by design.** Audio tracks are not rendered, media controls are not registered, and wallpaper playback stays out of Now Playing.
- **Made for macOS desktops.** Wallpaper windows remain below icons and normal apps, ignore input, follow Spaces, and adapt to display hot-plugging and layout changes.
- **Local and private.** There are no accounts, uploads, ads, analytics, or telemetry. Desktop playback references videos where you keep them; both optional Lock Screen integrations disclose their local files and system effects before activation.
- **Power aware.** Playback pauses for sleep and lock, supports reduced-motion preferences, and offers Automatic, Battery Saver, and Maximum profiles.
- **Optional Lock Screen integrations.** A public-framework screen saver handles explicit saver starts; a separate, private Tahoe experiment can register a prepared video or gradient with the native Aerial pipeline. Both are reversible and carry important platform limitations described below.

## Requirements

- macOS 14 Sonoma or later
- Apple silicon recommended; release builds are Universal (`arm64` and `x86_64`)

Built-in scenes and custom gradients need no media file. Video wallpapers require a locally stored movie playable by AVFoundation.

Motionpaper is developed and performance-tested primarily on Apple silicon. Intel support is included, but older Intel GPUs may need the Battery Saver profile for high-resolution sources.

## Install

1. Download the newest `.zip` archive and matching `.sha256` file from [GitHub Releases](https://github.com/4luckynikita/motionpaper/releases).
2. With both downloads in the same directory, verify the archive before expanding it:

```sh
shasum -a 256 -c Motionpaper-1.1.0-macOS-universal.zip.sha256
```

3. Expand the ZIP and move `Motionpaper.app` to `/Applications`.
4. Open Motionpaper and choose a video, or start with the built-in Aurora scene.

Motionpaper is distributed directly through GitHub, not through the Mac App Store. The v1.1.0 community binary is ad-hoc signed and **not notarized** because no Apple Developer ID is available to this project yet. After attempting to open it once, use **System Settings → Privacy & Security → Open Anyway**, review the warning, authenticate, and confirm. Never disable Gatekeeper or run quarantine-removal commands; only approve a build downloaded from this repository's Releases page.

## Get started

1. Launch Motionpaper. It appears in the menu bar and opens its welcome window on first run.
2. In Welcome, choose **Choose a Video…** or **Use Aurora**.
3. Create a gradient from a blank canvas or one of nine presets, or add videos by dropping them into the Library or choosing **Import Video**.
4. Choose **Set on All Displays**, or unlink displays and assign each one from the Displays view.
5. Adjust Fill/Fit, focal point, and 100–180% scene zoom independently for each screen if needed.
6. Use the menu-bar control to pause, resume, quickly switch wallpapers, or open settings.

Motionpaper advertises MP4, MOV, and M4V files. H.264 and HEVC offer the broadest hardware-decoding support. Other formats may work when macOS reports them as playable. Audio-only, DRM-protected, corrupt, and unsupported files are rejected without replacing the wallpaper already in use.

### Multiple displays

“Same wallpaper on every display” means one synchronized canonical frame with an independent crop for each display. A 16:10 MacBook panel, a 16:9 external monitor, and a portrait display each receive a complete frame fitted to their own bounds. Built-in scenes and videos follow the same rule. You can also unlink displays and assign a different wallpaper to each one.

Display assignments survive rearrangement and reconnection. Linking displays synchronizes wallpaper selection and playback while preserving each monitor's own crop, focal point, and zoom. Newly seen displays inherit the all-display framing; known displays recover their previous settings.

### Custom gradients

Choose **New Gradient** in the Library to start from a blank canvas or any built-in scene. The Color collection includes Aurora, Afterglow, and Moon Tide; the Dark collection adds Obsidian, Graphite, Noir, Moonlight, Ember, and Black Glass. Built-ins are immutable templates: **Customize** creates a separate library item that can be edited, duplicated, renamed, or removed without changing the original.

<p align="center">
  <img src="docs/images/motionpaper-dark-collection.png" width="960" alt="Motionpaper Dark collection showing six low-light generative wallpaper presets">
</p>

<p align="center">
  <img src="docs/images/motionpaper-gradient-studio.png" width="960" alt="Motionpaper gradient editor with a live preview, movement styles, and color controls">
</p>

A gradient is one to eight colors, each with a strength and softness, plus a background, a movement style, speed, movement, and color size. **Shuffle Paths** gives the same colors new motion. Six colors is the practical maximum for battery-friendly multi-display use; seven and eight are available but cost more power. The editor keeps changes in a private draft until **Save** or **Save & Apply**, so moving a slider cannot repeatedly rebuild an active Lock Screen copy.

The saved gradient speed is part of the wallpaper and therefore carries into generated screen-saver and native Lock Screen media. The Speed setting in **Settings** is a desktop-wide multiplier for temporarily speeding up or slowing down all live wallpaper playback.

### Playback and power

- **Automatic** uses the source frame rate and pauses when the session is locked, screens are asleep, or macOS reports serious thermal pressure.
- **Battery Saver** limits rendering to 30 fps and pauses in Low Power Mode.
- **Maximum** renders up to the active display's refresh rate, including 120 fps sources on ProMotion hardware.

Pausing freezes the current frame and stops active decode/render work. Motionpaper also honors the macOS Reduce Motion preference unless you explicitly override it.

## Lock Screen

macOS Tahoe goes straight to the lock screen when you press Control–Command–Q, press the power button, or close the lid, and it draws the system wallpaper behind the clock. Motionpaper has three levels, from safest to most experimental:

- **Still wallpaper (on by default).** When you apply a wallpaper, Motionpaper sets the Mac's own wallpaper to a full-resolution still of it with public API, so the lock screen matches your desktop. Turn it off on the Lock Screen page.
- **Screen saver.** A public `ScreenSaver.framework` plug-in plays the exact wallpaper after your Mac sits idle, and keeps playing behind the password prompt if the saver locks the Mac. Install it from the Lock Screen page, then in **System Settings › Wallpaper › Screen Saver** choose **Custom** and pick **Motionpaper** under **Other**. See [LOCK_SCREEN.md](docs/LOCK_SCREEN.md).
- **Native lock screen (experimental).** Registers your wallpaper as one of macOS's Aerial wallpapers, so the real lock screen animates on every lock path. It edits private per-user wallpaper files, backs up the originals first, and **Restore** removes only what Motionpaper added. It has been tested on macOS 26.5.1 (25F80) and 26.6.2 (25G83); other Tahoe builds show a warning but can try it. When macOS rebuilds its Aerial catalog (which drops third-party entries), Motionpaper notices within a minute and adds your wallpaper back. See [NATIVE_LOCK_SCREEN.md](docs/NATIVE_LOCK_SCREEN.md) for every file it touches.

None of these change passwords or authentication, and none can animate FileVault unlock, cold boot, or the logged-out login window.

## Build from source

You need a current Xcode installation capable of building a macOS 14 deployment target, plus the Xcode command-line tools.

```sh
git clone https://github.com/4luckynikita/motionpaper.git
cd motionpaper
make build
open build/Release/Motionpaper.app
```

Useful commands:

```sh
make test       # Run the test suite
make lint       # Check Swift and shell formatting
make verify     # Build and validate the Universal bundles
make release    # Assemble the local release artifact
```

You can also open `Package.swift` directly in Xcode and run the Motionpaper executable. Release assembly remains script-driven so the same path produces both architecture slices and the companion bundle. Local builds use the signing configuration available on your Mac; this repository does not promise notarization or Mac App Store packaging.

## Project notes

- [Architecture](docs/ARCHITECTURE.md)
- [Lock Screen companion](docs/LOCK_SCREEN.md)
- [Native Lock Screen integration](docs/NATIVE_LOCK_SCREEN.md)
- [Privacy](docs/PRIVACY.md)
- [Changelog](CHANGELOG.md)

## Contributing and security

Contributions are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md).

Please do not disclose a vulnerability in a public issue. Follow the private reporting process in [SECURITY.md](SECURITY.md).

## License

Motionpaper is available under the [MIT License](LICENSE).
