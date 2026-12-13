# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- Six dark gradients: Obsidian, Graphite, Noir, Moonlight, Ember and Black Glass.
- Three movement styles for gradients: Sway, Orbit and Wander. Gradients saved earlier keep Sway.
- The Library is split into Gradients and Videos.
- Import Video can add Apple's Aerials that macOS has already downloaded. Drift keeps its own copy, because macOS deletes Aerial videos when it refreshes its list.

### Changed

- Motionpaper is now called Drift, with a new icon and a matching menu bar icon. Settings, the library and an installed native lock screen carry over, since the app's internal identifiers and its `Application Support/Motionpaper` folder are unchanged.
- The lock screen shows a still of your wallpaper by default. Drift sets it as the Mac's wallpaper, which Tahoe draws behind the lock screen. You can turn this off.
- The native lock screen works on macOS 26.6.2 and can be tried on other Tahoe builds after a warning. When macOS drops it from the Aerial list, Drift notices and adds it back instead of leaving a blank "?" wallpaper.
- The native lock screen code is about 900 lines smaller. It restarts Apple's wallpaper agent after writing instead of pausing it during the write.
- Gradients run at 30 fps unless the energy profile is Maximum, and displays showing the same gradient share the work. This roughly halves their CPU use.
- The screen saver starts on the wallpaper's first frame, and changes apply without logging out.
- Fewer sections: Library, Displays, Lock Screen and Settings. Playback, General and About are now part of Settings.
- The gradient editor is simpler. It talks about colors instead of fields and drops the R/G/B number boxes, and new gradients start with two colors.
- Gradients blend colors in OKLab, so complementary colors no longer meet through gray and there are no dark patches or vignette. Saved gradients keep their settings but look different; the built-in ones were retuned.
- Quick Switch in the menu bar lists the current wallpaper first, then up to two of yours, then built-ins.

### Fixed

- Wallpapers, videos included, no longer look washed out. Gamma was applied twice.
- `make build` works with current Xcode.
- Changing a built-in gradient now updates the native lock screen copy.

## [1.1.0] - 2026-09-05

### Added

- A gradient editor. Start blank or from a built-in, pick one to eight colors, and adjust the motion with a live preview.
- Per-display zoom. Linked displays share the wallpaper but keep their own crop, focal point and zoom.
- The screen saver plays gradients as well as videos.
- An experimental native lock screen for macOS Tahoe 26.5.1 that registers your wallpaper as an Aerial, so Control–Command–Q, the power button and the lid all show it animated. See [NATIVE_LOCK_SCREEN.md](docs/NATIVE_LOCK_SCREEN.md).

### Fixed

- Large displays no longer show a circular vignette.
- Fill/Fit, focal point and zoom work for gradients, not only videos.
- Paused or static gradients stop using the display link.
- Switching wallpapers quickly no longer leaves stale work running.
- The native lock screen no longer breaks after the first unlock (missing HEVC temporal-layer metadata).
- Imported videos keep their last frame when converted for the lock screen.
- Notices no longer appear twice or reopen the menu bar popover.
- Launch at Login stays in sync with System Settings, and moved video files are found again after relaunch.
- Importing a video adds it to the Library without applying it, except during onboarding.

## [1.0.0] - 2026-09-04

First release: a menu bar app for macOS 14 and later that plays local videos or a built-in gradient as a silent, looping wallpaper. It supports per-display Fill/Fit and focal point, keeps assignments when displays change, has Automatic, Battery Saver and Maximum energy profiles, pauses on lock, sleep, Low Power Mode and heat, and includes an optional screen saver. No accounts, analytics or uploads.

[Unreleased]: https://github.com/4luckynikita/drift/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/4luckynikita/drift/releases/tag/v1.1.0
[1.0.0]: https://github.com/4luckynikita/drift/releases/tag/v1.0.0
