<p align="center">
  <img src="assets/app-icon.png" width="144" height="144" alt="Motionpaper app icon">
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

Motionpaper turns a local video into a silent, continuously looping desktop wallpaper. It is designed for the details that make a wallpaper utility disappear into the Mac: independent crops on every display, synchronized playback, click-through desktop windows, sensible power behavior, and no surprise appearance in Control Center's **Now Playing** panel.

The configured macOS wallpaper stays untouched underneath Motionpaper. Quit the app and the ordinary desktop returns immediately.

<p align="center">
  <img src="docs/images/motionpaper-library.png" width="960" alt="Motionpaper Library showing built-in live wallpapers and playback status">
</p>

## Highlights

- **Native and efficient.** AVFoundation decoding—hardware-accelerated where the codec and Mac support it—feeds Metal-backed renderers; the same video shown on multiple displays shares one source pipeline.
- **Correct on every display.** Each screen gets its own aspect-fill, fit, and focal-point transform. Motionpaper never stretches one giant canvas across the display arrangement.
- **Silent by design.** Audio tracks are not rendered, media controls are not registered, and wallpaper playback stays out of Now Playing.
- **Made for macOS desktops.** Wallpaper windows remain below icons and normal apps, ignore input, follow Spaces, and adapt to display hot-plugging and layout changes.
- **Local and private.** There are no accounts, uploads, ads, analytics, or telemetry. Desktop playback references videos where you keep them; the optional screen-saver companion discloses its local compatibility copy before installation.
- **Power aware.** Playback pauses for sleep and lock, supports reduced-motion preferences, and offers Automatic, Battery Saver, and Maximum profiles.
- **Optional lock-screen companion.** A bundled screen saver can be installed for the current user, with important platform limitations described below.

## Requirements

- macOS 14 Sonoma or later
- Apple silicon recommended; release builds are Universal (`arm64` and `x86_64`)

The three built-in scenes need no media file. Custom wallpapers require a locally stored video playable by AVFoundation.

Motionpaper is developed and performance-tested primarily on Apple silicon. Intel support is included, but older Intel GPUs may need the Battery Saver profile for high-resolution sources.

## Install

1. Download the newest `.zip` archive and matching `.sha256` file from [GitHub Releases](https://github.com/4luckynikita/motionpaper/releases).
2. With both downloads in the same directory, verify the archive before expanding it:

```sh
shasum -a 256 -c Motionpaper-1.0.0-macOS-universal.zip.sha256
```

3. Expand the ZIP and move `Motionpaper.app` to `/Applications`.
4. Open Motionpaper and choose a video, or start with the built-in Aurora scene.

Motionpaper is distributed directly through GitHub, not through the Mac App Store. The v1.0.0 community binary is ad-hoc signed and **not notarized** because no Apple Developer ID is available to this project yet. After attempting to open it once, use **System Settings → Privacy & Security → Open Anyway**, review the warning, authenticate, and confirm. Never disable Gatekeeper or run quarantine-removal commands; only approve a build downloaded from this repository's Releases page.

## Get started

1. Launch Motionpaper. It appears in the menu bar and opens its welcome window on first run.
2. In Welcome, choose **Choose a Video…** or **Use Aurora**.
3. Later, add more videos by dropping them into the Library or choosing **Import Video**.
4. Choose **Set on All Displays**, or unlink displays and assign each one from the Displays view.
5. Adjust Fill/Fit and the focal point for each screen if needed.
6. Use the menu-bar control to pause, resume, quickly switch wallpapers, or open settings.

Motionpaper advertises MP4, MOV, and M4V files. H.264 and HEVC offer the broadest hardware-decoding support. Other formats may work when macOS reports them as playable. Audio-only, DRM-protected, corrupt, and unsupported files are rejected without replacing the wallpaper already in use.

### Multiple displays

“Same wallpaper on every display” means one synchronized video with an independent crop for each display. A 16:10 MacBook panel, a 16:9 external monitor, and a portrait display each receive a complete frame fitted to their own bounds. You can also unlink displays and assign a different video to each one.

Display assignments survive rearrangement and reconnection. Newly seen displays inherit the all-display assignment; known displays recover their previous settings.

### Playback and power

- **Automatic** uses the source frame rate and pauses when the session is locked, screens are asleep, or macOS reports serious thermal pressure.
- **Battery Saver** limits rendering to 30 fps and pauses in Low Power Mode.
- **Maximum** renders up to the active display's refresh rate, including 120 fps sources on ProMotion hardware.

Pausing freezes the current frame and stops active decode/render work. Motionpaper also honors the macOS Reduce Motion preference unless you explicitly override it.

## Lock Screen (experimental)

Motionpaper includes a public `ScreenSaver.framework` companion at `Motionpaper.app/Contents/PlugIns/Motionpaper.saver`. Installing it from Motionpaper copies the plug-in to `~/Library/Screen Savers` for the current user; you then select it manually in **System Settings → Wallpaper → Screen Saver**.

This feature is **EXPERIMENTAL AND UNTESTED on macOS 26.5.1**. On Tahoe, Control–Command–Q may show the static system wallpaper instead of immediately presenting a third-party screen saver. Motionpaper therefore provides **Start Selected Screen Saver**, which launches Apple's system ScreenSaverEngine after confirming the companion is installed. The engine starts whichever saver is selected in System Settings; macOS then locks according to the user's **Require password after screen saver begins** setting. That setting is **Immediately** on the test Mac, but authentication presentation and lid-wake behavior remain unverified. Motionpaper cannot animate FileVault unlock, cold boot, or a logged-out login screen.

macOS 26 also has acknowledged legacy screen-saver host bugs involving secondary displays, duplicate previews, lifecycle callbacks, and cached black screens. Multi-display Lock Screen behavior is therefore **OS-dependent and untested**, even though desktop multi-display playback is supported. The ad-hoc-signed companion may require its own approval in Privacy & Security. See the troubleshooting and recovery steps in the companion document before enabling it.

Installation is optional, per-user, reversible, and requires no administrator access. Read [Lock Screen behavior and test instructions](docs/LOCK_SCREEN.md) before enabling it.

Because the system screen-saver host cannot reuse the app's live file access, enabling a video for Lock Screen stages a local compatibility file at `~/Library/Application Support/Motionpaper/Lock Screen/current.mov`. Motionpaper first attempts a space-efficient hard link and otherwise copies the file; the saver builds a video-only playback composition and never decodes its audio. The staged file is never uploaded and is removed when you uninstall the feature.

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
- [Privacy](docs/PRIVACY.md)
- [Changelog](CHANGELOG.md)

## Contributing and security

Contributions are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), and follow the [Code of Conduct](CODE_OF_CONDUCT.md).

Please do not disclose a vulnerability in a public issue. Follow the private reporting process in [SECURITY.md](SECURITY.md).

## License

Motionpaper is available under the [MIT License](LICENSE).
