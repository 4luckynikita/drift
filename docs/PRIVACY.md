# Motionpaper Privacy

Motionpaper is a local desktop utility. It does not require an account and does not monetize or analyze your activity.

## Short version

- Your videos stay on your Mac.
- Motionpaper does not contain ads, analytics, telemetry, or tracking.
- Wallpaper playback does not use the microphone, camera, Accessibility, or Screen Recording permissions.
- Motionpaper does not render audio and does not register with Now Playing.
- The optional screen-saver companion is installed only after an explicit click and only for the current user; its disclosed video compatibility copy never leaves the Mac.

## Data Motionpaper uses locally

To restore your setup, Motionpaper stores `~/Library/Application Support/Motionpaper/state.json`, a small local configuration containing:

- References to videos you selected
- User-visible wallpaper titles and media metadata such as duration, dimensions, frame rate, and codec; poster frames are cached only in memory while the app runs
- Per-display wallpaper assignment, Fill/Fit mode, and focal point
- Playback, power, Reduce Motion override, and launch-at-login preferences

Desktop playback references source videos in place. If you explicitly enable a video for the Lock Screen companion, Motionpaper stages a compatibility file at `~/Library/Application Support/Motionpaper/Lock Screen/current.mov` because the system screen-saver host cannot reuse the app's live file access. A small local `current.json` record identifies the source used for that staging operation. Motionpaper prefers a space-efficient hard link and falls back to a full copy across volumes. The saver selects only the video track during playback, so audio is never decoded. The staged file and record remain local and are removed with the companion's local data.

During a run, Motionpaper may keep a bounded local list of recent operational errors so it can explain a failure or prepare user-initiated diagnostics. It does not send that information automatically.

Motionpaper also reads display identity and geometry so assignments survive rearrangement and reconnection. It does not need or use a display's human owner, device location, or Apple Account information.

Source videos are referenced in place rather than copied into a cloud service. Configuration remains inside the signed-in user's local account. Poster thumbnails are kept in memory only and disappear when the app exits. Removing a library entry removes Motionpaper's record and in-memory cache; it does not delete the original video.

## Data Motionpaper does not transmit

Motionpaper does not send any of the following off your Mac:

- Video files, decoded frames, thumbnails, filenames, filesystem paths, or security-scoped bookmark data
- Usage analytics, interaction events, or performance telemetry
- Advertising identifiers or cross-app tracking data
- Contacts, calendars, photos libraries, browser history, or clipboard contents
- Passwords, authentication data, keystrokes, microphone input, or camera input
- Apple Account information or precise location

There is no Motionpaper server and no retention by the project maintainer.

## Network access

Core import, playback, settings, and screen-saver behavior require no network connection. Motionpaper does not support remote video URLs or arbitrary HTML wallpapers.

If you choose a command that opens the project website or GitHub Releases, your default browser handles that request under its own privacy settings. Downloading an update or release from GitHub is subject to [GitHub's privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement). Motionpaper does not attach your library or display configuration to that request.

## System integrations

### Local files

Motionpaper opens only files you choose. A persistent local reference allows the app to find that media after relaunch. If a file moves or its volume disconnects, Motionpaper marks it unavailable and waits for you to locate it or reconnect the volume.

### Displays and power state

The app observes display configuration, screen sleep/wake, session lock/unlock, Low Power Mode, thermal pressure, and relevant accessibility display preferences. These signals are used locally to place windows and suspend rendering. They are not recorded as behavioral analytics or transmitted.

### Launch at login

If you enable Launch at Login, Motionpaper registers itself with Apple's `SMAppService`. You can turn it off from Motionpaper or from macOS Login Items settings.

### Screen-saver companion

The optional companion is copied to `~/Library/Screen Savers/Motionpaper.saver` only after you choose Install. For video playback it reads the staged compatibility file described above through a video-only composition; it has no audio or upload path. See [LOCK_SCREEN.md](LOCK_SCREEN.md) for its behavior and limitations.

## Permissions

Normal operation does not require:

- Administrator or root access
- Accessibility access
- Screen Recording
- Microphone or camera access
- Contacts, Calendar, Photos, or Location access

Importing a file naturally grants access to that selected local item under macOS filesystem rules. A future feature that changes this permission footprint must update this document before release.

## Diagnostics and issue reports

Motionpaper does not send diagnostics automatically. Before attaching logs or screenshots to a public issue, inspect them and remove usernames, local paths, wallpaper titles, notification content, display serial information, and any other identifying data. Never attach a personal source video when a synthetic reproduction will work.

Security-sensitive reports must use the private process in [SECURITY.md](../SECURITY.md).

## Removing Motionpaper

Quit Motionpaper, disable Launch at Login, uninstall the lock-screen companion if it was enabled, and move `Motionpaper.app` to the Trash. To erase the remaining library and preference record, delete `~/Library/Application Support/Motionpaper`. Motionpaper has no one-click “erase all data” control in v1.0.0.

Removing Motionpaper never removes the source videos it referenced and never changes the underlying macOS wallpaper.

## Changes to this document

Privacy-impacting changes are documented in the changelog and in this file. A contribution that introduces data transmission, broader permissions, or a third-party service must be explicit and reviewed as a product and security change—not hidden inside an unrelated update.
