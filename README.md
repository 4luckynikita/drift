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

Choose **New Gradient** in the Library to start from a blank canvas or any built-in scene. The Color collection includes Aurora, Afterglow, and Moon Tide; the Dark collection adds Obsidian, Graphite, Noir, Moonlight, Ember, and Black Glass. Built-ins are immutable templates: **Customize Preset** creates a separate library item that can be edited, duplicated, renamed, or removed without changing the original.

<p align="center">
  <img src="docs/images/motionpaper-dark-collection.png" width="960" alt="Motionpaper Dark collection showing six low-light generative wallpaper presets">
</p>

<p align="center">
  <img src="docs/images/motionpaper-gradient-studio.png" width="960" alt="Motionpaper Gradient Studio editing a four-field custom wallpaper with an exact live preview">
</p>

Each custom gradient stores its background, one to eight moving color fields, field strength and spread, overall field scale, movement style, motion amount, motion speed, and deterministic motion seed directly in Motionpaper's local settings. Six fields is the recommended practical maximum for battery-friendly multi-display use; fields seven and eight are available for more complex compositions. The editor keeps changes in a private draft until **Save** or **Save & Apply**, so moving a slider cannot repeatedly rebuild an active Lock Screen copy.

The saved gradient speed is part of the wallpaper and therefore carries into generated screen-saver and native Lock Screen media. The separate Playback speed setting is a desktop-wide multiplier for temporarily speeding up or slowing down all live wallpaper playback.

### Playback and power

- **Automatic** uses the source frame rate and pauses when the session is locked, screens are asleep, or macOS reports serious thermal pressure.
- **Battery Saver** limits rendering to 30 fps and pauses in Low Power Mode.
- **Maximum** renders up to the active display's refresh rate, including 120 fps sources on ProMotion hardware.

Pausing freezes the current frame and stops active decode/render work. Motionpaper also honors the macOS Reduce Motion preference unless you explicitly override it.

## Lock Screen experiments

Motionpaper has two distinct, optional integrations. Neither changes passwords or authentication policy, and neither can animate FileVault unlock, cold boot, or a logged-out login screen.

### Screen-saver companion

Motionpaper includes a public `ScreenSaver.framework` companion at `Motionpaper.app/Contents/PlugIns/Motionpaper.saver`. Installing it from Motionpaper copies the plug-in to `~/Library/Screen Savers` for the current user; you then select it manually in **System Settings → Wallpaper → Screen Saver**.

The companion remains **EXPERIMENTAL**. Its preview and Motionpaper's **Start Selected Screen Saver** action have been verified on the target macOS 26.5.1 Mac. Direct Control–Command–Q and power/Touch ID locking on that machine bypass the legacy saver and show the current system wallpaper instead. The explicit action launches Apple's system ScreenSaverEngine after confirming the companion is installed; macOS then locks according to the user's **Require password after screen saver begins** setting. The legacy companion's lid-wake behavior remains unverified. Motionpaper cannot animate FileVault unlock, cold boot, or a logged-out login screen.

macOS 26 also has acknowledged legacy screen-saver host bugs involving secondary displays, duplicate previews, lifecycle callbacks, and cached black screens. Multi-display Lock Screen behavior is therefore **OS-dependent and untested**, even though desktop multi-display playback is supported. The ad-hoc-signed companion may require its own approval in Privacy & Security. See the troubleshooting and recovery steps in the companion document before enabling it.

Installation is optional, per-user, reversible, and requires no administrator access. Read [screen-saver behavior and test instructions](docs/LOCK_SCREEN.md) before enabling it.

Because the system screen-saver host cannot reuse the app's live state or file access, Motionpaper stages a local compatibility movie at `~/Library/Application Support/Motionpaper/Lock Screen/current.mov`. Videos use a space-efficient hard link when possible and otherwise a local copy; procedural wallpapers are rendered into an exact silent loop. When both Lock Screen integrations need the same procedural pixels, they share one validated render through a marker-owned process-local directory in macOS's temporary-file area rather than running two encoders. That transient derivative is normally removed at process teardown; after interruption, a later Motionpaper launch removes it only when its recorded process no longer exists and its ownership marker is intact. The saver builds a video-only playback composition and never decodes audio. The staged file is fingerprinted, reused while current, never uploaded, and removed when you uninstall the feature.

### Native Tahoe integration

Tahoe's immediate-lock path may show the system wallpaper without starting the selected screen saver. Motionpaper therefore includes a separate, opt-in experiment that renders or transcodes the current Motionpaper item into a compatible silent video, registers it in the current user's private Aerial manifest, and selects it through the per-user wallpaper store. Apple remains responsible for drawing the wallpaper and authentication surface.

This feature is **PRIVATE AND EXPERIMENTAL on macOS 26.5.1 (build 25F80)**. Repeated Control–Command–Q, Power/Touch ID, lid close/wake, and long-loop playback are verified on one 2023 14-inch M3 Pro MacBook Pro; multi-display Lock Screen behavior remains unverified. Activation is allowlisted only on that exact audited build, and restore remains available after an update. It changes the actual macOS desktop wallpaper and selected screen saver for all displays and Spaces. During activation or restore, an independent watchdog briefly pauses the current user's `WallpaperAgent` and Aerial extension, terminates only those frozen process identities, and makes a non-forcing launchd start request—even if Motionpaper exits midway—so stale state cannot be flushed over the transaction. Motionpaper reports success only after a different trusted agent and the expected committed state independently verify. After activation, Motionpaper leaves lock and unlock lifecycle management to macOS; it does not intercept lock input or restart wallpaper processes at lock time. While the native selection remains active, changing Motionpaper's all-display item automatically prepares and installs a new copy unless macOS now contains a newer choice. Imported videos, all nine built-in procedural scenes, and saved custom gradients are supported.

The integration changes only per-user files beneath `~/Library/Application Support/com.apple.wallpaper` and keeps its backups and ownership receipt beneath `~/Library/Application Support/Motionpaper/Native Lock Screen`. It requires no administrator access, SIP change, system-file replacement, input interception, or authentication modification. Disable it from Motionpaper before deleting the app. Read [Native Lock Screen Integration](docs/NATIVE_LOCK_SCREEN.md) for every changed path, backup and recovery behavior, limitations, and research sources before opting in.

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

Contributions are welcome. Start with [CONTRIBUTING.md](CONTRIBUTING.md), and follow the [Code of Conduct](CODE_OF_CONDUCT.md).

Please do not disclose a vulnerability in a public issue. Follow the private reporting process in [SECURITY.md](SECURITY.md).

## License

Motionpaper is available under the [MIT License](LICENSE).
