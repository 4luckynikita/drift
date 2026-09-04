# Lock Screen Companion

> **Experimental and untested on this machine.** The companion changes files in your user Library. Neither manual-lock nor lid-wake presentation has been physically verified on macOS 26.5.1. Read the limits and known OS bugs below before installing.

## What Motionpaper provides

Motionpaper includes a screen-saver plug-in implemented with Apple's public [`ScreenSaver.framework`](https://developer.apple.com/documentation/screensaver). The bundled plug-in is located at:

```text
Motionpaper.app/Contents/PlugIns/Motionpaper.saver
```

Choosing **Install Companion** in Motionpaper copies it for the current user to:

```text
~/Library/Screen Savers/Motionpaper.saver
```

The app does not select the screen saver on your behalf. After installation, open **System Settings → Wallpaper → Screen Saver** and select Motionpaper manually.

Apple documents [how to lock the screen](https://support.apple.com/guide/mac-help/mchl8e8b6a34/mac) and [how to start a configured screen saver](https://support.apple.com/guide/mac-help/mchl4b68853d/mac). On Tahoe, Control–Command–Q may keep showing the static system wallpaper instead of immediately presenting a third-party saver. Legacy `.saver` modules remain hosted through macOS's compatibility path, and their presentation around the authentication UI remains controlled by macOS.

## Expected behavior

The intended path is:

1. A user is signed in, Motionpaper.saver is installed, and Motionpaper is selected in System Settings.
2. The user chooses **Start Selected Screen Saver** in Motionpaper.
3. Motionpaper validates its companion and asks Apple's `/System/Library/CoreServices/ScreenSaverEngine.app` to start the currently selected screen saver.
4. macOS applies the user's **Require password after screen saver begins** setting. It is set to **Immediately** on the test Mac; Motionpaper neither reads nor changes that security policy.
5. Motionpaper.saver renders the staged all-displays video silently with aspect fill. If the all-displays choice is one of Motionpaper's procedural scenes—or no staged video is usable—the saver shows its own built-in animated fallback.
6. macOS may place, blur, replace, or otherwise compose its authentication UI above that animation.

The screen saver is a separate macOS-hosted process. The main Motionpaper app does not need to remain visually open, and it never draws over password fields or authentication controls.

## Explicitly unsupported

Motionpaper cannot animate:

- FileVault unlock before a user session exists
- The cold-boot login screen
- A logged-out user-selection or login screen
- Authentication surfaces where macOS chooses a static image
- The selected video if its staged compatibility file is unavailable when the screen saver starts

Lid-wake behavior is **UNTESTED on macOS 26.5.1**. A Mac opened from sleep may show a system-owned still image even when manual lock uses Motionpaper.saver successfully. That is not evidence that the desktop renderer is broken.

Multi-display Lock Screen behavior is also **UNTESTED and OS-dependent**. The linked Apple Developer Forums thread documents unresolved macOS 26 legacy-saver bugs involving missing secondary-display output, duplicate preview/full-screen instances, omitted lifecycle callbacks, and cached black screens. Motionpaper defensively tears down detached/hidden playback, but it cannot repair defects in the system host.

Motionpaper does not promise to stay visible behind every revision of the macOS password prompt. Apple owns that secure surface and can change its composition without maintaining third-party screen-saver behavior.

## System changes and safety

Installing the companion makes scoped, per-user filesystem changes. It creates or replaces Motionpaper's own bundle at `~/Library/Screen Savers/Motionpaper.saver`. Motionpaper requires its bundled ownership marker and expected metadata, and refuses to update or remove bundles that do not match. The app may also stage the current all-displays video in its Application Support directory. Deliberate same-user tampering is outside this ownership boundary.

It does **not**:

- Request an administrator password
- Write to `/System` or `/Library/Screen Savers`
- Disable or modify System Integrity Protection
- Change Gatekeeper globally
- Install a launch daemon or privileged helper
- Patch, inject into, or replace `loginwindow`
- Read passwords, authentication state, keyboard input, microphone, or camera data
- Change the FileVault or boot login background

Installation and removal are explicit operations. Before uninstalling, select a different screen saver in System Settings to avoid leaving macOS pointed at a removed, cached legacy module. **Uninstall Companion** moves only the marker-verified per-user `Motionpaper.saver` bundle to Trash and removes Motionpaper's staged compatibility file. It does not delete source videos or alter the selected macOS wallpaper.

If the same destination already contains an unrecognized bundle, stop rather than deleting it silently. The app should only replace a companion it can identify as its own.

## Media and privacy

The system screen-saver host cannot reuse Motionpaper's live access to a video elsewhere on disk. When a video is enabled for Lock Screen, Motionpaper stages a local compatibility file at:

```text
~/Library/Application Support/Motionpaper/Lock Screen/current.mov
```

Motionpaper first attempts a space-efficient hard link and falls back to a full copy when the source is on another volume. Large copies run serially in the background, and rapid changes commit only the newest result. The saver constructs a composition from only its video track, so source audio is never decoded. It does not upload media, fetch remote pages, output audio, publish Now Playing metadata, or receive input. Uninstalling the companion removes the staged file without touching the original.

A small `current.json` sidecar records the local source path, file identity, size, and modification date so Motionpaper can avoid unnecessary multi-gigabyte copies without mistaking a different same-sized video for the current one. It never leaves the Mac and is removed on uninstall.

Files on removable volumes or cloud-provider placeholders must be locally available while Motionpaper prepares the compatibility file. Once staging completes, the original path is not needed at lock time. A full copy is independent; a hard link shares the same underlying file data, so an in-place edit is reflected in both links. If no valid staged file is present, the saver uses its built-in fallback rather than repeatedly prompting, displaying black, or blocking the lock screen.

The v1.0.0 community release is ad-hoc signed and not notarized. macOS may require separate approval for the copied plug-in under **System Settings → Privacy & Security**. Do not disable Gatekeeper, remove quarantine recursively, or weaken system security to load it.

## Manual test procedure

Perform this test only after reviewing the system-change section above:

1. In Motionpaper, open **Lock Screen — Experimental**.
2. Choose **Install Companion** and confirm that the app reports the per-user destination.
3. Open System Settings and select Motionpaper under **Wallpaper → Screen Saver**.
4. Use the system Preview control first. Confirm on the main display that animation is silent and exits immediately on input. Treat secondary-display rendering as a separate, unverified result on macOS 26.
5. Save work, then choose **Start Selected Screen Saver** in Motionpaper. This starts the selected saver through Apple's system engine; it does not change the password requirement.
6. Record whether animation remains visible before and while the authentication UI appears. Do not include a visible password or private notification content in a bug-report recording.
7. Unlock, then test Control–Command–Q separately. Record a static system wallpaper on this path as a Tahoe composition result, not as proof that the explicit screen-saver path failed.
8. Confirm that desktop playback resumes once, without duplicate windows.
9. Sleep the Mac, wake it by opening the lid, and record that result separately as **untested lid-wake behavior**.
10. Select a different screen saver in System Settings, then choose **Uninstall Companion** in Motionpaper. Verify that `~/Library/Screen Savers/Motionpaper.saver` no longer exists and that the replacement still works.

Include the Mac model, exact macOS build, display layout, manual-lock result, and lid-wake result in a report. Do not attach personal wallpaper media; use a synthetic sample if the source itself matters.

## Troubleshooting

### Motionpaper is not listed in System Settings

- Confirm the bundle exists at `~/Library/Screen Savers/Motionpaper.saver`.
- Quit and reopen System Settings.
- Uninstall and reinstall from the same version of Motionpaper.
- If macOS reports the module as incompatible, uninstall it and include the exact error in a bug report.
- For the ad-hoc-signed v1.0.0 binary, attempt the preview once, then check **System Settings → Privacy & Security** for an explicit approval option. Never disable Gatekeeper globally.

### Preview is duplicated, a secondary display is black, or old instances linger

These are reported macOS 26 legacy-saver host failures, not supported behavior. Select another screen saver, preview it and exit, then quit and reopen System Settings before reselecting Motionpaper. If the host remains stuck, reboot. Do not repeatedly install copies or use private process-killing workarounds. See the [macOS 26 Screen Saver issues thread](https://developer.apple.com/forums/thread/787444) acknowledged by Apple Developer Technical Support.

### Preview works but Control–Command–Q is static

Use Motionpaper's **Start Selected Screen Saver** action and test Control–Command–Q separately. The latter may continue to show Tahoe's static system wallpaper. The explicit action starts the selected saver, while macOS decides whether and when to require authentication from the user's Lock Screen settings. Report the exact macOS version and which path you tested. Do not disable SIP, change protected files, or install third-party login-window modifications to work around it.

### The saver uses the fallback

Return to Motionpaper and confirm that compatibility-media preparation finished. Cloud-only files must be downloaded and removable drives must remain connected until staging completes. A completed full copy does not require the original at lock time.

### Uninstall cannot identify the installed bundle

Do not remove an unfamiliar bundle through Motionpaper. Inspect `~/Library/Screen Savers` in Finder and report the installed bundle's version and signing information.
