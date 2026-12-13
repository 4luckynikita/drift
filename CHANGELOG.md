# Changelog

All notable changes to Motionpaper are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added

- A six-scene Dark collection with two monochrome looks, cool graphite and moonlight palettes, a low ember glow, and a glassy blue-black preset. Every scene can be cloned into the gradient editor.
- Gradient movement styles: Drift keeps each color near its own spot, Orbit circles the whole arrangement around the screen, and Wander sends each color on its own path. Color presets now use Orbit and dark presets use Wander; gradients saved earlier keep Drift.

### Added

- The Library is split into Gradients and Videos sections.
- Import Video can add Apple's Aerials that macOS has already downloaded. Motionpaper copies the video into its own folder first, because macOS deletes Aerial videos when it refreshes the catalog. Removing the item from the Library deletes the copy.

### Changed

- The lock screen now shows a still of your wallpaper by default. Motionpaper sets the Mac's own wallpaper to a full-resolution frame of it with public API, since Tahoe draws that behind the lock screen.
- Native Lock Screen works on macOS 26.6.2 (25G83) and can be tried on other Tahoe builds after a warning. It now notices when macOS rebuilds its Aerial catalog and adds your wallpaper back, instead of leaving a blank "?" wallpaper.
- Native Lock Screen is about 900 lines smaller. It restarts Apple's wallpaper agent after writing instead of freezing it during the write, keeps rollback copies of the small files in memory instead of an on-disk workspace, and drops a second lock and a duplicate disk-space calculation.
- Gradients draw at 30 fps unless the energy profile is Maximum, and linked displays share one color grid per frame, roughly halving their CPU cost.
- The screen saver opens on the wallpaper's first frame instead of a placeholder gradient, and updates take effect immediately instead of after logging out.
- A simpler app: four sections (Library, Displays, Lock Screen, Settings) instead of six, with Playback, General and About merged into Settings and the standard About panel in the app menu. Lock Screen is two short cards with the technical details behind a disclosure. The gradient editor talks about colors instead of fields, drops the R/G/B number boxes, and new gradients start with two colors on Orbit.
- The app logo appears in the sidebar and Settings, and the menu bar icon matches the size of other status items.
- README screenshots are rendered at 2x.
- Gradients now mix the chosen colors in OKLab instead of screen-blending glows over a background. Any palette stays vivid, complementary colors no longer meet through gray, the background no longer shows through as dark patches, and the vignette is gone. Saved gradients keep their settings, though they render differently; built-in presets were retuned.
- Menu-bar Quick Switch now keeps the active wallpaper first, includes up to two available personal items, and always retains a built-in fallback as the bundled catalog grows.

### Fixed

- Desktop wallpapers, videos included, no longer look washed out. Gamma was encoded twice when rendering into the desktop drawable.
- `make build` works with current Xcode, whose `lipo` accepts one architecture per `-verify_arch`.
- Include the resolved procedural pixel contract in native Lock Screen source fingerprints so a tuned built-in scene cannot leave an older generated movie installed.

## [1.1.0] - 2026-09-05

### Added

- A local custom-gradient studio with blank and built-in starting presets, exact live previews, RGB/hex editing, one to eight configurable color fields, saved motion controls, and deterministic motion seeds.
- Independent per-display scene zoom, with linked displays now sharing wallpaper selection while retaining their own crop, focal point, and zoom.
- Exact generated compatibility movies for procedural wallpapers in the public screen-saver companion.
- Opt-in native Aerial integration for imported videos, built-in scenes, and saved custom gradients on macOS Tahoe, designed to supply the system wallpaper path used by immediate Lock Screen presentation without intercepting lock input or changing authentication policy.
- Native registration that remains passive during lock and unlock transitions, leaving screen-saver lifecycle management to macOS without intercepting input or restarting wallpaper processes at lock time.
- A complete native Lock Screen safety and recovery guide covering every per-user file, rollback behavior, unsupported login surfaces, and the feature's private research provenance.

### Fixed

- Correct the procedural vignette's Core Image radius units and soften radial falloff so large 16:9 displays no longer expose a giant circular mask.
- Use one canonical procedural renderer for desktop windows, app previews, legacy screen-saver media, and native Aerial preparation.
- Make Fill/Fit, focal-point, and zoom framing work for procedural wallpapers as well as videos.
- Stop display-link ticks for fully static gradients and coalesce paused preview updates into a single render.
- Cancel superseded legacy compatibility preparation, clean only ownership-marked abandoned workspaces, and reuse one validated procedural derivative when native and screen-saver integrations request identical media.
- Preserve the visible global crop when migrating older linked-display settings and repair malformed gradient field identifiers deterministically so unchanged media is not regenerated after relaunch.
- Serialize release-output assembly so concurrent developer builds cannot nest or invalidate the signed app bundle.
- Encode and validate the HEVC temporal-layer metadata required by Tahoe's native Aerial player, preventing the first unlock from poisoning subsequent Lock Screen playback.
- Prevent a successful native activation from being reported as failed when `WallpaperAgent` respawns during watchdog cleanup; success now requires independent verification of a fresh trusted agent and the expected committed state.
- Finish post-commit wallpaper-service convergence after a quit or task cancellation so a completed native transaction cannot be surfaced as an interrupted failure.
- Preserve the final frame and exact duration when transcoding imported videos whose composition output omits sample durations.
- Present each app notice from exactly one active Motionpaper window so an alert cannot reopen the menu-bar popover or appear twice.
- Make the menu-bar artwork fill its hero area instead of leaving an empty strip above the preview.
- Resume an interrupted native-copy synchronization after relaunch while avoiding needless re-encoding when the selected source is already current.
- Cancel superseded decoder preparation when wallpapers are switched rapidly, bound the thumbnail cache, and keep missing-video recovery actionable.
- Reconcile Launch at Login approval with macOS, recover product windows reliably from Finder or Dock, and refresh resolvable moved-file bookmarks after relaunch.
- Keep normal imports library-only unless the onboarding flow explicitly asks to apply the new video.

### Security

- Native wallpaper changes are constrained to the signed-in user's Application Support directories and guarded by path validation, ownership identifiers, media hashes, atomic file transactions, persistent backups while active, and conditional restoration that preserves a newer user-selected wallpaper.
- Activation, update, and restore reserve transaction and rollback headroom before changing live files; ambiguous mixed per-display selections and unsafe working-directory links fail without mutation.
- Wallpaper-process coordination targets only Apple executables whose process identities were verified before the transaction; it never signals every same-named process owned by the user.
- The private native integration remains explicitly **EXPERIMENTAL** and gated to macOS 26.5.1 build 25F80. Repeated Control–Command–Q, Power/Touch ID, lid close/wake, and long-loop playback are hardware-validated on one 2023 14-inch M3 Pro MacBook Pro; multi-display Lock Screen behavior remains unverified.

## [1.0.0] - 2026-09-04

### Added

- Native menu-bar app and first-run experience for macOS 14 and later.
- Local video library with drag-and-drop import, validation, poster artwork, metadata, and repair of missing file references.
- Shared AVFoundation video decode feeding Metal-backed per-display renderers.
- Silent, continuously looping playback that preserves the last frame across loop seeks and does not register Now Playing media controls.
- Independent Fill/Fit and focal-point configuration for every display, with synchronized same-source playback.
- Persistent display assignments that recover after display rearrangement, hot-plugging, mirroring, rotation, and clamshell changes.
- Automatic, Battery Saver, and Maximum playback profiles.
- Pause and recovery behavior for lock, sleep, wake, Low Power Mode, and thermal pressure, with surfaced decode errors.
- Built-in wallpaper and safe fallback behavior so a media failure never leaves a black desktop.
- Launch-at-login support and persisted library, display, and playback preferences.
- VoiceOver labels and actions, keyboard shortcuts and focus, system contrast adaptation, and Reduce Motion behavior.
- Experimental per-user `Motionpaper.saver` companion, bundled with the app and installed or removed only on explicit request.
- Universal release build support for Apple silicon and Intel Macs.
- Local-only privacy model with no account, analytics, telemetry, or media upload.

[Unreleased]: https://github.com/4luckynikita/motionpaper/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/4luckynikita/motionpaper/releases/tag/v1.1.0
[1.0.0]: https://github.com/4luckynikita/motionpaper/releases/tag/v1.0.0
