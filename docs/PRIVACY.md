# Motionpaper Privacy

Motionpaper is a local desktop utility. It does not require an account and does not monetize or analyze your activity.

## Short version

- Your videos stay on your Mac.
- Motionpaper does not contain ads, analytics, telemetry, or tracking.
- Wallpaper playback does not use the microphone, camera, Accessibility, or Screen Recording permissions.
- Motionpaper does not render audio and does not register with Now Playing.
- By default, Motionpaper sets your Mac's wallpaper to a still of the Motionpaper wallpaper so the lock screen matches. You can turn this off on the Lock Screen page.
- The optional screen-saver companion is installed only after an explicit click and only for the current user; its disclosed compatibility movie never leaves the Mac.
- The separate native Tahoe Lock Screen experiment is also opt-in. It changes only the current user's private wallpaper files, keeps local backups and an ownership receipt while active, and requires no administrator or input-monitoring permission.

## Data Motionpaper uses locally

To restore your setup, Motionpaper stores `~/Library/Application Support/Motionpaper/state.json`, a small local configuration containing:

- References to videos you selected
- User-visible wallpaper titles and media metadata such as duration, dimensions, frame rate, and codec; poster frames are cached only in memory while the app runs
- Saved custom-gradient colors, movement style, and motion settings
- Per-display wallpaper assignment, Fill/Fit mode, focal point, background color, and scene zoom
- Playback, power, Reduce Motion override, launch-at-login, and lock screen still preferences

Desktop playback references source videos in place. While **Show your wallpaper on the lock screen** is on (the default), Motionpaper writes one PNG still per display to `~/Library/Application Support/Motionpaper/System Wallpaper/` and sets it as the macOS wallpaper for that display, replacing the previous one each time the wallpaper changes. The stills are rendered locally and never leave the Mac.

If you install the Lock Screen companion, Motionpaper stages the selected all-displays item at `~/Library/Application Support/Motionpaper/Lock Screen/current.mov` because the system screen-saver host cannot reuse the app's live renderer or file access. A small local `current.json` record identifies the content used for that operation. For video, Motionpaper prefers a space-efficient hard link and falls back to a full copy across volumes; for a built-in or saved custom gradient, it locally renders the canonical scene into a silent compatibility movie. The saver selects only the video track during playback, so audio is never decoded. The staged file and record remain local and are removed with the companion's local data.

If the screen-saver companion and native Lock Screen request the same procedural wallpaper during one app run, Motionpaper keeps only the most recent validated derivative in an ownership-marked, mode-0700 directory beneath the current user's macOS temporary directory. This avoids rendering the same loop twice. Consumers receive a hard link when possible or a private copy otherwise. The cache object attempts removal when it is torn down, but process termination is not treated as a cleanup guarantee: a later Motionpaper process reclaims only an exactly marked cache whose recorded process no longer exists, and macOS may also purge temporary data. The cache never contains an imported source video.

If you separately enable the native Tahoe Lock Screen experiment, Motionpaper uses these additional local paths:

```text
~/Library/Application Support/Motionpaper/Native Lock Screen/Backups/
~/Library/Application Support/Motionpaper/Native Lock Screen/Prepared/
~/Library/Application Support/com.apple.wallpaper/aerials/manifest/entries.json
~/Library/Application Support/com.apple.wallpaper/aerials/videos/<asset-uuid>.mov
~/Library/Application Support/com.apple.wallpaper/aerials/thumbnails/<asset-uuid>.png
~/Library/Application Support/com.apple.wallpaper/Store/Index.plist
```

`Prepared` contains a silent compatibility movie and PNG preview transcoded from an imported video or rendered from a built-in scene or saved custom gradient. The Apple Aerial directories receive an installed copy and a manifest entry containing the wallpaper's display title. `Backups` holds the pre-integration Aerial manifest and wallpaper store plus an ownership receipt containing generated identifiers, filenames, and SHA-256 hashes. The backup files can include wallpaper choices and local file URLs already present in those system-owned stores, so treat them as private local configuration. They are not uploaded.

`Backups` also contains a small `.lifecycle.lock` file and may temporarily contain ownership-marked `.transaction*` rollback workspaces during activation, update, restore, or interrupted-operation recovery.

Prepared files are removed after installation; recognized crash leftovers older than one day are reclaimed on a later launch. The original-file backups and ownership receipt remain only while the native integration is active and are removed after a successful, ownership-verified disable; the empty working directories and `.lifecycle.lock` may remain. Motionpaper does not restore an old wallpaper selection over a newer one that you chose after activation.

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

Motionpaper opens only files you choose. A persistent local reference often lets the app follow a moved file and refresh its saved path after relaunch without prompting. If that reference can no longer be resolved or its volume disconnects, Motionpaper marks the video unavailable and waits for you to locate it or reconnect the volume.

### Displays and power state

The app observes display configuration, screen sleep/wake, session lock/unlock, Low Power Mode, thermal pressure, and relevant accessibility display preferences. These signals are used locally to place windows and suspend rendering. They are not recorded as behavioral analytics or transmitted.

### Launch at login

If you enable Launch at Login, Motionpaper registers itself with Apple's `SMAppService`. You can turn it off from Motionpaper or from macOS Login Items settings.

### Screen-saver companion

The optional companion is copied to `~/Library/Screen Savers/Motionpaper.saver` only after you choose Install. It reads the staged compatibility movie described above through a video-only composition; it has no audio or upload path. See [LOCK_SCREEN.md](LOCK_SCREEN.md) for its behavior and limitations.

### Native Tahoe Lock Screen integration

The optional native experiment registers a locally prepared video and its display title in the signed-in user's private Aerial manifest and selects it in that user's wallpaper store. That linked selection temporarily replaces the current desktop wallpaper, Idle/screen-saver selection, and per-display/per-Space choices. For activation and restore, an independent local watchdog briefly pauses the current user's `WallpaperAgent` and `WallpaperAerialsExtension`, terminates only those frozen process identities, and makes a non-forcing launchd start request; this cleanup still runs if Motionpaper exits during the transaction. Motionpaper then independently requires a different trusted agent and the expected committed state. While the native selection remains active, changing Motionpaper's all-display wallpaper automatically prepares and registers a fresh copy. Motionpaper does not observe lock-state events, intercept lock input, inspect passwords or authentication results, or restart wallpaper processes during lock and unlock. It does not modify either executable or send them media over the network.

This changes the actual macOS wallpaper selection for all displays and Spaces while active. Motionpaper tags its manifest entries with an installation identifier and hashes installed media before later replacing or removing it. If a path or entry does not match that ownership record, Motionpaper leaves it in place and reports a conflict. See [NATIVE_LOCK_SCREEN.md](NATIVE_LOCK_SCREEN.md) for the exact modifications, restore rules, physical validation scope, and remaining platform limits.

## Permissions

Normal operation does not require:

- Administrator or root access
- Accessibility access
- Screen Recording
- Microphone or camera access
- Contacts, Calendar, Photos, or Location access

Importing a file naturally grants access to that selected local item under macOS filesystem rules. A future feature that changes this permission footprint must update this document before release.

The native Tahoe experiment uses undocumented per-user wallpaper data, but it does not require administrator or root access, Accessibility, Input Monitoring, Screen Recording, a privileged helper, or changes to SIP, FileVault, Gatekeeper, Secure Boot, or authentication policy.

## Diagnostics and issue reports

Motionpaper does not send diagnostics automatically. Before attaching logs or screenshots to a public issue, inspect them and remove usernames, local paths, wallpaper titles, notification content, display serial information, and any other identifying data. Never attach a personal source video when a synthetic reproduction will work.

Security-sensitive reports must use the private process in [SECURITY.md](../SECURITY.md).

## Removing Motionpaper

Quit Motionpaper, disable Launch at Login, disable the native Lock Screen experiment if it was enabled, uninstall the screen-saver companion if it was installed, and then move `Motionpaper.app` to the Trash. Disable the native integration before deleting application data: its backups and ownership receipt are needed to restore the previous wallpaper safely and remove only Motionpaper-owned Aerial files. To erase the remaining library and preference record afterward, delete `~/Library/Application Support/Motionpaper`. Motionpaper has no one-click “erase all data” control in v1.1.0.

Removing Motionpaper never removes the source videos it referenced. The lock screen still changes the macOS wallpaper to a file in Motionpaper's folder, so pick another wallpaper in System Settings before deleting that folder. The native experiment also changes the wallpaper; its disable action restores the prior selection unless you already chose another wallpaper after activation, in which case that newer choice is preserved.

## Changes to this document

Privacy-impacting changes are documented in the changelog and in this file. A contribution that introduces data transmission, broader permissions, or a third-party service must be explicit and reviewed as a product and security change—not hidden inside an unrelated update.
