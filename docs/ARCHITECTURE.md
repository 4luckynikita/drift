# Motionpaper Architecture

This document describes the v1 architecture and the invariants behind it. Names here describe responsibilities; individual Swift types may be smaller or combined where that improves clarity.

## Design goals

Motionpaper is built around five non-negotiable properties:

1. Wallpaper windows behave like part of the desktop, not like application windows.
2. One source shown on several displays is decoded once and cropped independently.
3. Playback is silent and does not participate in system media controls.
4. Hardware and session changes recover without a black desktop or lost assignment.
5. Normal desktop playback never replaces the user's configured macOS wallpaper. The separate native Lock Screen experiment may change only the current user's wallpaper data after explicit consent, with ownership checks and guarded restoration.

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

 selected wallpaper ───► Aerial preparation + validation
                                  │ explicit Tahoe-only opt-in
                    ┌─────────────┴──────────────┐
                    ▼                            ▼
       Motionpaper-owned backup         per-user Apple wallpaper data
       and ownership receipt            manifest + media + linked store
                                                     │
                                                     ▼
                                  WallpaperAgent / Aerial extension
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

Each active, non-mirrored screen has its own Metal-backed render view. The renderer receives either a shared video pixel buffer or a procedural definition and calculates geometry from:

- Presentation dimensions after the track's preferred transform
- Display backing-pixel dimensions
- Fill or Fit mode
- A normalized focal point
- A bounded scene-zoom factor

Fill and Fit are per display. There is deliberately no v1 “span across displays” mode.

The renderer preserves aspect ratio. Fill scales until the display bounds are covered and offsets the overflow around the focal point. Fit scales until the complete frame is visible and clears uncovered space with the stored background color. Rotation, Retina scale, and drawable-size changes remain display-local concerns. v1 renders into an 8-bit sRGB drawable; it does not promise an HDR output pipeline.

Built-in scenes are immutable instances of the same definition used by custom gradients. A definition contains a background, one to eight stable color fields, strength and spread per field, overall field scale, motion amount, motion speed, and a deterministic seed. A definition also stores a movement style: Drift sways each color around its own spot, Orbit turns the whole arrangement once per loop, and Wander sends each color along its own path. Every path uses whole-number frequencies, so loops are seamless at any field count. The Color collection (Aurora, Afterglow, Moon Tide) uses Orbit, the Dark collection (Obsidian, Graphite, Noir, Moonlight, Ember, Black Glass) uses Wander, and every scene can be cloned into the editor.

`ProceduralColorField` evaluates a definition on a 192×108 grid. Each pixel is a Gaussian-weighted average of the field colors in OKLab, with partial chroma restoration so complementary colors do not meet through gray. The background only shows through when a gradient has a single field, or when every field has zero strength. The grid is upscaled bicubically, and the desktop adds a ±0.5 code-value dither to prevent banding in 8-bit output.

Procedural content uses a ten-second base motion model and 1920×1080 canonical canvas. The desktop samples the canonical Core Image graph live, then applies Fill/Fit, focal point, and zoom independently for each display. This prevents portrait and MacBook displays from reflowing the composition or changing field radii. A shared monotonic clock keeps desktop windows in phase, and the procedural drawable's long edge is capped at the canonical resolution before compositor scaling to avoid wasting fill rate on mathematically smooth gradients. Saved gradient speed changes the source loop duration; the desktop-wide playback preference multiplies that rate only at live playback time.

The same render graph supplies app previews and both Lock Screen preparation paths. Definitions are repaired once at persistence or source boundaries; the display hot loop consumes an already validated definition without rebuilding arrays or UUID sets every frame.

Render ticks are capped by source cadence, display refresh, and the selected energy profile. The most recent decoded video buffer remains available across duplicate ticks and pauses. Assignment reconciliation releases unreferenced video sources, and poster thumbnails live only in a bounded-by-library in-memory cache.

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

Normal desktop playback does not set `NSWorkspace.desktopImageURL` or rewrite system wallpaper preferences. Closing these windows reveals the user's existing wallpaper unless the user has separately enabled the native Lock Screen experiment; while that integration is active, the registered Aerial is the underlying system wallpaper.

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

When the app exits or crashes, the compositor removes its desktop windows and the currently configured macOS wallpaper remains. In the default configuration that is the user's preexisting wallpaper; while the separately enabled native experiment is active, it is Motionpaper's registered Aerial. Launch-at-login uses `SMAppService`; startup tolerates display enumeration and persisted media resolution becoming available asynchronously.

## Persistence and recovery

User state includes library records, embedded custom-gradient definitions, persistent media references, per-display assignments and framing, playback profile, login preference, and explicit paused state. Writes are versioned and atomic. Schema version 2 adds custom gradients and scene zoom; version 1 decodes with a neutral 100% zoom and is upgraded in memory without rewriting the only readable older file. When upgrading a linked v1 setup, every known display inherits the previously visible global framing so stale dormant crops cannot reappear under v2's independent framing model. Load-time repair clamps numeric values, bounds field counts, repairs duplicate field identifiers, removes duplicate library records, and replaces invalid references with the safe built-in wallpaper.

On corrupt state, Motionpaper preserves enough diagnostic context to report the failure, starts from safe defaults, and uses the built-in wallpaper rather than presenting a blank desktop. No preference write should destroy the only readable previous state.

Temporary media failures are distinct from permanent validation errors. Motionpaper retries a failed assignment when macOS mounts a volume; users can also Locate a moved file or reapply it. Corrupt or unsupported media requires user action.

## Screen-saver companion

The app bundle contains a separate public `ScreenSaver.framework` plug-in at `Contents/PlugIns/Motionpaper.saver`. It is not loaded into the main app process.

Installation occurs only after explicit user action and copies the plug-in into `~/Library/Screen Savers`. The user manually selects it in System Settings. Uninstall removes Motionpaper's per-user copy. There is no privileged helper, daemon, SIP change, `loginwindow` injection, or authentication modification.

The system screen-saver host cannot reuse the main app's live state or security-scoped file access. Motionpaper therefore stages the selected item at `~/Library/Application Support/Motionpaper/Lock Screen/current.mov`. Videos prefer a space-efficient hard link and fall back to a copy across volumes. Built-in and custom procedural definitions are rendered through the canonical graph into a fingerprinted silent compatibility movie that is reused until its pixel contract or renderer revision changes. Native and legacy requests for an identical definition/configuration are serialized and materialized from one validated process-local derivative under macOS's temporary directory. Its random directory is mode `0700` and marker-owned; teardown removes it when possible, and the next process reclaims only exact markers belonging to a dead PID. The saver selects only the staged file's video track and falls back to its internal procedural animation when the file is absent or invalid. This is app-private operational data and is removed when the companion is uninstalled.

The saver maintains the same no-audio rule and requests aspect-fill inside each view that the system host provides. Because macOS hosts it and owns both multi-display presentation and the authentication UI, availability of animation at a particular display or lock surface is a platform decision. See [LOCK_SCREEN.md](LOCK_SCREEN.md) for the remaining lid-wake and secondary-display limits on macOS 26.

## Native Aerial experiment

The native Lock Screen integration is a second, independent path for Tahoe. It exists because an immediate session lock may ask `loginwindow` to compose the native desktop wallpaper without starting the selected screen saver. Motionpaper transcodes an imported video or renders a built-in or custom procedural definition as an Aerial-compatible movie, registers an owned asset in the current user's private wallpaper manifest, and changes the per-user wallpaper store to a global linked Aerial selection. `WallpaperAgent` and Apple's Aerial extension render the resulting surfaces; Motionpaper never overlays or replaces authentication controls.

This is an undocumented integration, not a supported Apple API. It is **EXPERIMENTAL**, tested on macOS 26.5.1 (25F80) and 26.6.2 (25G83); other Tahoe builds may activate after a warning, and the structural checks still refuse unfamiliar files. When macOS rebuilds its Aerial catalog and drops the Motionpaper entry, the app detects that exact state (once a minute and at launch) and reinstalls the current wallpaper with the original backups untouched.

The live Apple-owned paths are:

```text
~/Library/Application Support/com.apple.wallpaper/aerials/manifest/entries.json
~/Library/Application Support/com.apple.wallpaper/aerials/videos/<asset-uuid>.mov
~/Library/Application Support/com.apple.wallpaper/aerials/thumbnails/<asset-uuid>.png
~/Library/Application Support/com.apple.wallpaper/Store/Index.plist
```

Motionpaper-owned recovery state is held at:

```text
~/Library/Application Support/Motionpaper/Native Lock Screen/Backups/
~/Library/Application Support/Motionpaper/Native Lock Screen/Prepared/
```

The backup directory also contains a persistent `.lifecycle.lock` and may briefly contain ownership-marked `.transaction*` rollback workspaces. These serialize multiple app instances and make interrupted filesystem operations detectable.

The preparation pipeline produces a silent `.mov` with exactly one HEVC Main 10 video track, conservative seek/key-frame properties, and a validated PNG preview. It does not alter imported source media. Built-in and custom procedural wallpapers are rendered locally into this same format from the canonical desktop scene graph, with the saved gradient speed baked into the movie duration.

Procedural preparation is cancellation-aware and globally serialized because two concurrent Core Image/VideoToolbox encodes would only double GPU and encoder pressure. A process-local, content-addressed derivative cache lets the legacy companion and native integration consume one validated render when their pixel contract and output settings match. The key excludes editor-only field identifiers and wallpaper titles, but includes every pixel-affecting value, output dimension, cadence, duration, and renderer revision. Cache materialization gives each transaction its own hard-linked or copied paths. Its temporary root is random, user-only, ownership-marked, and reclaimed only after its encoded owner process is no longer alive.

Filesystem changes are serialized as one ownership-aware transaction:

1. Validate canonical roots, reject symbolic links and unexpected file types, parse both live stores, and inspect compressed media.
2. Save the pre-integration manifest and wallpaper store, plus a receipt containing the installation UUID, asset UUID, owned filenames, and SHA-256 hashes. The owned manifest asset also records the current wallpaper's display title.
3. Stage prepared media and replacements, then atomically install the owned Aerial asset and linked selection.
4. Roll every touched path back if an operation fails before commit.
5. On update, mint a fresh asset UUID and remove only superseded data that still matches the receipt.
6. On disable, merge-remove only Motionpaper-tagged manifest entries. Restore previous wallpaper nodes only if the current linked selection still references Motionpaper's recorded asset; preserve any wallpaper the user selected afterward, and fail closed if an owned and newer choice coexist inside one private top-level node.

Filesystem rollback applies to failures before commit. Identity-scoped process replacement plus fresh-agent and committed-state verification follow commit; a failure there is surfaced as a recoverable installed state rather than an unsafe blind revert.

Changing to linked mode temporarily replaces the current desktop wallpaper, selected screen saver, and existing per-display/per-Space choices, so those nodes are backed up and the UI must disclose the effect before activation. During activation or restore, an independent `/bin/sh` watchdog holds the cross-process lock, briefly stops the current user's `WallpaperAgent` and Aerial extension, kills only those frozen identities, and issues a non-forcing launchd start request even if the app exits during the transaction. Motionpaper then independently requires a different trusted `WallpaperAgent` plus the expected committed native state; a demand-driven respawn is accepted. This can cause a brief desktop flash. While active, changing the all-display Motionpaper item automatically refreshes the native copy only if the full stored selection still exactly matches Motionpaper. Its persistent source fingerprint covers the wallpaper identity, live-file identity where applicable, resolved procedural pixel contract, and media-preparation revision, so tuning a built-in definition cannot leave a stale generated movie installed. After activation, Motionpaper leaves lock and unlock lifecycle management to macOS; it does not observe lock-state events or restart wallpaper processes at lock time. No system executable is changed, and no keyboard or authentication data is observed.

See [NATIVE_LOCK_SCREEN.md](NATIVE_LOCK_SCREEN.md) for the complete path inventory, recovery procedure, limitations, and research provenance.

## Privacy and network boundary

Core playback is entirely local. Motionpaper does not contain an account system, advertising SDK, analytics SDK, telemetry client, or upload path. User media, paths, frames, thumbnails, display data, and preferences stay on the Mac.

No Accessibility, Screen Recording, camera, microphone, or administrator permission is required. The native experiment likewise requires no root access, SIP change, protected-system write, input interception, or authentication plug-in. The project should continue to use the smallest practical set of Apple frameworks and entitlements.

See [PRIVACY.md](PRIVACY.md) for the user-facing data inventory.

## Testing strategy

Pure logic tests cover per-display crop/zoom transforms, focal-point clamping, stable built-in and field IDs, arbitrary-field seamless motion, custom-definition Codable round trips, v1-to-v2 state migration, persisted-state repair, atomic persistence, corrupt-state preservation, and missing-file validation.

The packaged executable also has self-test and synthetic-video decode smoke-test paths for release validation. Pure native-integration tests use isolated directory trees and mutation checkpoints to cover schema rejection, ownership collisions, atomic commit, rollback, update, and conditional restoration without touching live wallpaper data. These tests do not establish real Lock Screen behavior.

The procedural renderer has a separate, state-free developer performance gate:

```sh
make build
build/Release/Motionpaper.app/Contents/MacOS/Motionpaper --benchmark-gradients
```

It synchronously renders 3-, 6-, and 8-field scenes into three private 1920x1080 Metal textures, reports throughput, and verifies that each per-display filter workspace stops growing after warm-up. The measurements are informational because display hardware, thermal state, and concurrent load vary; the command deliberately enforces no hardware-speed threshold and never initializes the user's wallpaper state.

Manual tests remain required for compositor/window-level behavior, Spaces, Stage Manager, Now Playing exclusion, hardware decode, ProMotion, power measurements, display hot-plugging, the system screen-saver host, and every native Aerial presentation path. Native testing must separately record immediate lock, Touch ID/power, lid wake, subsequent locks after cache reuse, multiple displays, disable/restore, a later user wallpaper choice, and process interruption during activation. The isolated suite models process interruption; crash-consistent persistence across sudden power loss has not been established and is not a claimed guarantee.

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
- Modifying protected macOS system files or another user's wallpaper data
- Replacing, patching, or injecting into authentication and login-window components
- Mac App Store packaging
- FileVault, cold-boot, logged-out, or modified authentication screens

These are scope and trust decisions rather than accidental omissions. A proposal to change one should address privacy, energy, accessibility, failure recovery, and long-term maintenance—not just the happy-path demo.
