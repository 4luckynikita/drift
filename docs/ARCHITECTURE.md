# Architecture

Motionpaper is a menu bar app for macOS 14 and later. SwiftUI handles the windows you interact with (Library, Displays, Settings, Lock Screen); AppKit handles the desktop windows and system events. The code is split into two targets:

- `MotionpaperCore`: models, persistence, gradient math, video geometry, and the native lock screen file handling. Its tests run against temporary folders, never the real system.
- `Motionpaper`: the app itself, including rendering, windows, playback policy, UI, and the services that talk to macOS.

The screen saver is built separately from `ScreenSaver/Sources` and bundled into the app at `Contents/PlugIns/Motionpaper.saver`.

## How a frame gets on screen

`AppModel` holds the user's state and is the only thing the UI talks to. When the wallpaper or a setting changes, it hands the new state to `WallpaperCoordinator`, which:

1. creates one borderless window per active, non-mirrored display;
2. works out which source each display needs (a video or a gradient definition);
3. prepares any new video source and only swaps it in once it has produced a frame, so a bad file never blanks a working wallpaper;
4. releases sources nothing uses any more.

Each window has a Metal-backed `WallpaperRenderView`. Videos are decoded once per file with AVFoundation (`AVPlayerItemVideoOutput`), so several displays showing the same video share one decoder and the same frame timestamps. Each display wraps the shared `CVPixelBuffer` in a `CIImage` and applies its own Fill/Fit, focal point and zoom. Frames are never interpolated, and source audio is never rendered or published to Now Playing.

Gradients are drawn from a `ProceduralGradientDefinition`: a background, one to eight colors (each with a strength and softness), a movement style, speed, movement amount and a seed. `ProceduralColorField` evaluates the definition on a 192×108 grid, blending colors as Gaussian-weighted averages in OKLab so complementary colors don't meet through gray. Core Image upscales the grid bicubically and adds a small dither to avoid banding. Every motion path uses whole-number frequencies over a ten-second base loop, so loops are seamless. Gradients are laid out on a 1920×1080 canvas and then cropped per display like a video, so a portrait screen sees the same composition as a landscape one. Displays showing the same gradient round to the same frame time and share one grid, so the colors are computed once per frame. Gradients run at 30 fps unless the energy profile is Maximum.

The built-in gradients are definitions like any custom one. **Customize** copies one into the editor as a new library item.

## Desktop windows

Each wallpaper window covers the full `NSScreen.frame`, ignores the mouse, can't become key, joins every Space, and sits just below the desktop icons. Show Desktop, Mission Control, Stage Manager and full-screen apps leave it in place. When Motionpaper quits, the windows go away and the system wallpaper underneath shows.

That system wallpaper is, by default, a still of the Motionpaper wallpaper: `SystemWallpaperSync` renders one PNG per display and sets it with `NSWorkspace.setDesktopImageURL`, so the lock screen matches. Turning off "Show your wallpaper on the lock screen" stops that, and the user's own wallpaper is left alone.

## Displays

Displays are identified by Core Graphics display data rather than array order or name, so assignments and framing survive rearranging, docking and reconnecting. Screen-change notifications are debounced and reconciled in one idempotent pass that adds, removes and resizes windows without restarting sources that didn't change. New displays inherit the all-displays framing.

## Playback policy

What the user wants (playing or paused) is kept separate from the reasons playback is currently suspended: screen sleep, session lock, Low Power Mode on Battery Saver, serious thermal pressure (except on Maximum), or Reduce Motion. Suspension reasons are a set, so unlocking while the screens are still asleep doesn't resume early. The frame rate is the lowest of the source's own rate (times the playback speed), the display's refresh rate and the energy profile's cap.

## Library and persistence

State is saved to `~/Library/Application Support/Motionpaper/state.json` with atomic writes. Imported videos are stored as security-scoped bookmarks to the original files, which stay where they are. Apple Aerials are the exception: `AppleAerialLibrary` copies them into `Motionpaper/Videos/<asset ID>/` first, since macOS deletes its Aerial videos when it refreshes the catalog. Loading repairs out-of-range values, duplicate IDs and broken references, and a corrupt file is set aside rather than overwritten. The Library shows gradients and videos in separate sections.

A missing video marks its item unavailable instead of removing it, and **Locate Source** can reconnect it. Motionpaper retries when a volume mounts.

## Screen saver

The screen saver runs in macOS's screen saver host, so it can't share the app's renderer or file access. `LockScreenManager` copies the bundle to `~/Library/Screen Savers/` on request and keeps the current wallpaper at `Motionpaper/Lock Screen/current.mov`: a hard link (or copy) for videos, a rendered silent loop for gradients. A fingerprint in `current.json` avoids redoing that work. See [LOCK_SCREEN.md](LOCK_SCREEN.md).

## Native lock screen

On Tahoe, locking with Control–Command–Q, the power button or the lid shows the system wallpaper and skips the screen saver. The native lock screen option registers the current wallpaper as one of the user's Aerial wallpapers so that path animates too. It is undocumented, opt-in, and tested on macOS 26.5.1 and 26.6.2.

`AerialMediaPreparer` turns the wallpaper into a silent HEVC Main 10 `.mov` plus a PNG preview. `NativeAerialIntegration` (in Core) does the file changes: it backs up Apple's `entries.json` and `Index.plist`, writes a receipt of what it owns, then adds the video, preview, manifest entry and selection. If anything fails before the change is complete, it puts the original bytes back. `NativeLockScreenManager` (in the app) then restarts `WallpaperAgent` and its Aerial extension and waits for the new selection to hold for a second. Only after that does it delete an old asset it replaced, or, when restoring, the backups and receipt. That way, if the restarted agent brings an old selection back, there's still enough on record to undo it.

Restore removes only manifest entries tagged as Motionpaper's, and only puts the previous wallpaper back if the current selection is still Motionpaper's. When macOS refreshes its Aerial catalog and drops the entry, Motionpaper notices within a minute and installs it again. See [NATIVE_LOCK_SCREEN.md](NATIVE_LOCK_SCREEN.md) for the files, recovery and limits.

## Tests

`swift test` (or `make test`) covers geometry, gradient motion and seamless loops, state migration and repair, persistence, and the native lock screen file handling against temporary directory trees with injected failures. Window levels, Spaces, Now Playing, hardware decoding, display hot-plugging, the screen saver host and real lock screen behavior still need checking by hand.

## Out of scope

Web or remote wallpapers, audio, sync between Macs, spanning one image across displays, anything requiring administrator access, and anything that touches authentication or the login window.
