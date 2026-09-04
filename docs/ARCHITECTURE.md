# Motionpaper Architecture

This document describes the v1 architecture and the invariants behind it. Names here describe responsibilities; individual Swift types may be smaller or combined where that improves clarity.

## Design goals

Motionpaper is built around five non-negotiable properties:

1. Wallpaper windows behave like part of the desktop, not like application windows.
2. One source shown on several displays is decoded once and cropped independently.
3. Playback is silent and does not participate in system media controls.
4. Hardware and session changes recover without a black desktop or lost assignment.
5. The user's configured macOS wallpaper is never replaced or modified.

Motionpaper targets macOS 14 and later. Release builds contain Apple silicon and Intel slices, with Apple silicon as the primary performance target.

## System overview

```text
                         persistent library + preferences
                                      │
                                      ▼
 menu bar / SwiftUI window ───► application coordinator ◄── macOS lifecycle events
                                      │
                    ┌─────────────────┴─────────────────┐
                    ▼                                   ▼
             display coordinator                 playback policy
                    │                                   │
          one wallpaper window                         │
          per active display                           │
                    │                                   │
                    └──────────────┬────────────────────┘
                                   ▼
                         shared video source
                 AVFoundation + AVPlayerItemVideoOutput
                                   │
                              CVPixelBuffer
                                   │
                    CIImage + Metal-backed CIContext
                           ┌───────┴────────┐
                           ▼                ▼
                    display A crop    display B crop

 Motionpaper.app/Contents/PlugIns/Motionpaper.saver
                    │ explicit per-user installation
                    ▼
       ~/Library/Screen Savers/Motionpaper.saver
```

The app is an accessory/menu-bar process. SwiftUI owns the library, display, playback, and settings experience; AppKit owns desktop window placement and macOS lifecycle integration.

## Application coordination

The application coordinator is the composition root. It starts persistence, media inventory, display discovery, playback policy, and window reconciliation in that order. It also converts workspace, screen, power, accessibility, and thermal notifications into a small state model rather than allowing views or renderers to subscribe independently.

All visible state mutations and AppKit window operations happen on the main actor. Asset inspection and thumbnail generation may run asynchronously. Stale asynchronous work must be discarded by identity when the user changes assignment before it completes.

Render-source swaps are transactional:

1. Resolve the stored file reference.
2. Inspect the asset and verify a playable video track.
3. Prepare the playback source and obtain a renderable frame.
4. Atomically replace the source rendered in each affected wallpaper window.
5. Release the old source only when it has no remaining consumers.

An invalid replacement therefore cannot tear down a working wallpaper.

## Media library

A persisted library item has a stable app-generated identifier and records only what Motionpaper needs:

- Stable identifier and date added
- Persistent reference to the user-selected file
- User-visible title
- Duration, encoded dimensions, nominal frame rate, and codec metadata

Original media is referenced in place rather than copied. A moved or disconnected file leaves the library record intact so it can be relinked. Availability is derived at runtime, and disposable poster artwork is cached only in memory.

AVFoundation performs the authoritative compatibility check. File extensions are an affordance for the picker, not proof that a source is playable. Audio-only, protected, unreadable, zero-duration, and malformed assets fail validation before a render-source swap.

Motionpaper never renders source audio. The playback pipeline selects video, does not create an audio output path, and does not publish `MPNowPlayingInfoCenter` or remote-command state.

## Playback source and frame sharing

Each unique active video source owns one playback timeline and one AVFoundation decode path. `AVPlayerItemVideoOutput` exposes decoded frames as `CVPixelBuffer` objects. Each display wraps the shared buffer in a `CIImage`, applies its own geometry, and presents through a Metal-backed `CIContext`.

This arrangement matters for two reasons:

- Displays assigned the same video observe the same presentation timestamp.
- Adding another crop of the same video does not add another decoder.

Different assigned videos require separate source pipelines. After each source-preparation and reconciliation pass, the coordinator retains only sources needed by current assignments or still displayed as the safe fallback for a failed replacement.

The render clock follows the active display while respecting both source cadence and playback policy. Motionpaper does not interpolate frames: a 30 fps source remains 30 distinct frames on a 120 Hz display, while a 120 fps source can present at full cadence on compatible hardware. Pausing stops decode advancement and unnecessary display-link work.

Loop handling preserves the last valid pixel buffer while AVFoundation seeks back to the start, so source transitions and failures do not briefly expose black.

## Display rendering

Each active, non-mirrored screen has its own Metal-backed render view. The renderer receives a shared source pixel buffer and calculates geometry from:

- Presentation dimensions after the track's preferred transform
- Display backing-pixel dimensions
- Fill or Fit mode
- A normalized focal point

Fill and Fit are per display. There is deliberately no v1 “span across displays” mode.

The renderer preserves aspect ratio. Fill scales until the display bounds are covered and offsets the overflow around the focal point. Fit scales until the complete frame is visible and clears uncovered space with the stored background color. Rotation, Retina scale, and drawable-size changes remain display-local concerns. v1 renders into an 8-bit sRGB drawable; it does not promise an HDR output pipeline.

Video render ticks are capped by source cadence, display refresh, and the selected energy profile. The most recent decoded buffer remains available across duplicate ticks and pauses. Built-in scenes use compositor-driven Core Animation layers, allowing the hidden menu-bar process to remain idle instead of running a SwiftUI or Metal frame loop. Assignment reconciliation releases unreferenced video sources, and poster thumbnails live only in a bounded-by-library in-memory cache.

## Desktop windows

The display coordinator reconciles one borderless AppKit wallpaper window for every active, non-mirrored `NSScreen`.

Each window:

- Uses `NSScreen.frame`, not `visibleFrame`
- Has no title bar, shadow, activation, or window controls
- Is opaque at the compositor boundary
- Ignores mouse events and cannot become key or main
- Sits above the system wallpaper but immediately below desktop icons/widgets
- Joins all Spaces, remains stationary, and is excluded from normal window cycling
- Remains below normal and full-screen application content

The exact window level is treated as a tested platform integration detail, not a generic “always on bottom” assumption. Desktop icons must remain selectable and draggable, and Show Desktop, Mission Control, Stage Manager, and full-screen Spaces must not promote the wallpaper into an application surface.

Motionpaper does not set `NSWorkspace.desktopImageURL` or rewrite system wallpaper preferences. Closing these windows reveals the user's existing wallpaper.

## Display identity and reconciliation

Array order and localized display names are not stable identifiers. Motionpaper derives a persistent display identity from Core Graphics display identity data and keeps runtime display IDs separate from persisted profiles.

Reconciliation is debounced because one physical event can generate several screen-parameter notifications. A reconciliation pass:

1. Enumerates active screens and mirror relationships.
2. Matches them to persisted profiles.
3. Removes windows for absent or newly mirrored screens.
4. Creates or resizes windows for active screens.
5. Applies the previous display-specific assignment or the all-display fallback.
6. Rebinds views to shared playback sources without restarting unaffected sources.

This same path handles docking, undocking, clamshell mode, display rotation, resolution/scaling changes, and arrangement updates. It must be idempotent: repeated notifications cannot produce duplicate windows or decoders.

## Playback policy and lifecycle

Playback intent and effective playback state are separate. A user may intend “playing” while policy temporarily suspends work for screen sleep or lock. Removing the transient reason resumes the previous intent exactly once.

Inputs to effective playback include:

- User play/pause choice
- Screen sleep and wake
- Session lock and unlock
- Low Power Mode
- Thermal pressure
- Reduce Motion
- Selected Automatic, Battery Saver, or Maximum profile

Suspension reasons are modeled as a set, not a stack of pause/resume commands. This prevents an unlock notification from incorrectly resuming while the display is still asleep or the user explicitly paused.

When the app exits or crashes, the compositor removes its desktop windows and the existing macOS wallpaper remains. Launch-at-login uses `SMAppService`; startup tolerates display enumeration and persisted media resolution becoming available asynchronously.

## Persistence and recovery

User state includes library records, persistent media references, per-display assignments and geometry, playback profile, login preference, and explicit paused state. Writes are versioned and atomic. A schema version allows future migrations, while load-time repair clamps numeric values, removes duplicate records, and replaces invalid references with the safe built-in wallpaper.

On corrupt state, Motionpaper preserves enough diagnostic context to report the failure, starts from safe defaults, and uses the built-in wallpaper rather than presenting a blank desktop. No preference write should destroy the only readable previous state.

Temporary media failures are distinct from permanent validation errors. Motionpaper retries a failed assignment when macOS mounts a volume; users can also Locate a moved file or reapply it. Corrupt or unsupported media requires user action.

## Screen-saver companion

The app bundle contains a separate public `ScreenSaver.framework` plug-in at `Contents/PlugIns/Motionpaper.saver`. It is not loaded into the main app process.

Installation occurs only after explicit user action and copies the plug-in into `~/Library/Screen Savers`. The user manually selects it in System Settings. Uninstall removes Motionpaper's per-user copy. There is no privileged helper, daemon, SIP change, `loginwindow` injection, or authentication modification.

The system screen-saver host cannot reuse the main app's live security-scoped file access. When a video is selected for the companion, Motionpaper stages it at `~/Library/Application Support/Motionpaper/Lock Screen/current.mov`, preferring a space-efficient hard link and falling back to a copy across volumes. The saver selects only the staged file's video track and falls back to its procedural animation when the file is absent or invalid. This is app-private operational data, can consume roughly the size of the source video in the copy case, and is removed when the companion is uninstalled.

The saver maintains the same no-audio rule and requests aspect-fill inside each view that the system host provides. Because macOS hosts it and owns both multi-display presentation and the authentication UI, availability of animation at a particular display or lock surface is a platform decision. See [LOCK_SCREEN.md](LOCK_SCREEN.md) for the untested macOS 26 boundary.

## Privacy and network boundary

Core playback is entirely local. Motionpaper does not contain an account system, advertising SDK, analytics SDK, telemetry client, or upload path. User media, paths, frames, thumbnails, display data, and preferences stay on the Mac.

No Accessibility, Screen Recording, camera, microphone, or administrator permission is required. The project should continue to use the smallest practical set of Apple frameworks and entitlements.

See [PRIVACY.md](PRIVACY.md) for the user-facing data inventory.

## Testing strategy

Pure logic tests cover per-display crop transforms, focal-point clamping, stable built-in IDs, Codable round trips, persisted-state repair, atomic persistence, corrupt-state preservation, and missing-file validation.

The packaged executable also has self-test and synthetic-video decode smoke-test paths for release validation. Manual tests remain required for compositor/window-level behavior, Spaces, Stage Manager, Now Playing exclusion, hardware decode, ProMotion, power measurements, display hot-plugging, and the system screen-saver host.

The supported developer commands are:

```sh
make build
make test
make release
```

For IDE development, open `Package.swift` in Xcode. The canonical universal release path remains `make build` because it assembles both architecture slices and the separately compiled screen-saver bundle; `make verify` validates the result.

## Deliberate v1 non-goals

- Arbitrary HTML or remote web wallpapers
- Network streams
- Audio or audio-reactive wallpapers
- Cross-device synchronization
- Spanning one frame across multiple displays
- Replacing the macOS wallpaper database
- Mac App Store packaging
- FileVault, cold-boot, logged-out, or modified authentication screens

These are scope and trust decisions rather than accidental omissions. A proposal to change one should address privacy, energy, accessibility, failure recovery, and long-term maintenance—not just the happy-path demo.
