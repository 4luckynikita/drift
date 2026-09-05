# Lock Screen Companion

> **Experimental.** Preview and Motionpaper's explicit **Start Selected Screen Saver** action are verified on the target macOS 26.5.1 Mac. Direct Control–Command–Q and power/Touch ID locks on that machine bypass the legacy saver; lid wake and secondary-display presentation remain unverified. Read the limits and known OS bugs below before installing.

This document covers Motionpaper's public-framework screen-saver companion. Motionpaper also has a separate, opt-in [native Tahoe Lock Screen experiment](NATIVE_LOCK_SCREEN.md) that changes the current user's private Aerial wallpaper data. Their files are installed and removed independently, but native enable temporarily replaces Tahoe's selected screen-saver node; switching back to the companion can therefore require selecting it again in System Settings.

| Integration | What macOS starts | Content | Per-user system data changed |
| --- | --- | --- | --- |
| Screen-saver companion | `ScreenSaverEngine` and `Motionpaper.saver` | Staged video or exact rendered gradient; built-in fallback | `~/Library/Screen Savers/Motionpaper.saver` |
| Native Tahoe experiment | `WallpaperAgent` and Apple's Aerial extension | Prepared silent movie from a video or gradient | Aerial manifest, media, preview, and wallpaper-store selection |

The native integration is hardware-validated for repeated direct lock, Power/Touch ID, lid close/wake, and long-loop playback on one M3 Pro MacBook Pro running macOS 26.5.1 build 25F80, the only build currently allowlisted for activation. Its multi-display Lock Screen behavior remains unverified. For the companion, preview and the explicit start action are verified, while direct lock is confirmed to bypass it on the target Mac.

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

Apple documents [how to lock the screen](https://support.apple.com/guide/mac-help/mchl8e8b6a34/mac) and [how to start a configured screen saver](https://support.apple.com/guide/mac-help/mchl4b68853d/mac). On Tahoe, Control–Command–Q may keep showing the current system wallpaper instead of immediately presenting a third-party saver. Legacy `.saver` modules remain hosted through macOS's compatibility path, and their presentation around the authentication UI remains controlled by macOS.

## Expected behavior

The intended path is:

1. A user is signed in, Motionpaper.saver is installed, and Motionpaper is selected in System Settings.
2. The user chooses **Start Selected Screen Saver** in Motionpaper.
3. Motionpaper validates its companion and asks Apple's `/System/Library/CoreServices/ScreenSaverEngine.app` to start the currently selected screen saver.
4. macOS applies the user's **Require password after screen saver begins** setting. It is set to **Immediately** on the test Mac; Motionpaper neither reads nor changes that security policy.
5. Motionpaper.saver renders the staged all-displays movie silently with aspect fill. For a built-in or saved custom gradient, Motionpaper prepares that movie from the same canonical scene graph used on the desktop. If no staged movie is usable, the saver shows its internal animated fallback.
6. macOS may place, blur, replace, or otherwise compose its authentication UI above that animation.

The screen saver is a separate macOS-hosted process. The main Motionpaper app does not need to remain visually open, and it never draws over password fields or authentication controls.

## Explicitly unsupported

Motionpaper cannot animate:

- FileVault unlock before a user session exists
- The cold-boot login screen
- A logged-out user-selection or login screen
- Authentication surfaces where macOS chooses a static image
- The selected item if its staged compatibility movie is unavailable when the screen saver starts

Lid-wake behavior is **UNTESTED on macOS 26.5.1**. A Mac opened from sleep may show a system-owned still image even when manual lock uses Motionpaper.saver successfully. That is not evidence that the desktop renderer is broken.

Multi-display Lock Screen behavior is also **UNTESTED and OS-dependent**. The linked Apple Developer Forums thread documents unresolved macOS 26 legacy-saver bugs involving missing secondary-display output, duplicate preview/full-screen instances, omitted lifecycle callbacks, and cached black screens. Motionpaper defensively tears down detached/hidden playback, but it cannot repair defects in the system host.

Motionpaper does not promise to stay visible behind every revision of the macOS password prompt. Apple owns that secure surface and can change its composition without maintaining third-party screen-saver behavior.

For a local video, the separate native experiment is designed for the case where immediate lock chooses the system wallpaper rather than this screen saver. It is not an escalation of the companion and does not make the companion's behavior more deterministic. Review its additional filesystem effects before enabling it.

## System changes and safety

Installing the companion makes scoped, per-user filesystem changes. It creates or replaces Motionpaper's own bundle at `~/Library/Screen Savers/Motionpaper.saver`. Motionpaper requires its bundled ownership marker and expected metadata, and refuses to update or remove bundles that do not match. The app may also stage the current all-displays item as a compatibility movie in its Application Support directory. Deliberate same-user tampering is outside this ownership boundary.

It does **not**:

- Request an administrator password
- Write to `/System` or `/Library/Screen Savers`
- Disable or modify System Integrity Protection
- Change Gatekeeper globally
- Install a launch daemon or privileged helper
- Patch, inject into, or replace `loginwindow`
- Read passwords, authentication state, keyboard input, microphone, or camera data
- Change the FileVault or boot login background

Those statements apply to the screen-saver companion described here. The separate native experiment still avoids administrator access, protected system files, and authentication changes, but it intentionally changes the signed-in user's actual wallpaper selection and private per-user Aerial files. See [NATIVE_LOCK_SCREEN.md](NATIVE_LOCK_SCREEN.md) for its exact paths and guarded restore behavior.

Installation and removal are explicit operations. Before uninstalling, select a different screen saver in System Settings to avoid leaving macOS pointed at a removed, cached legacy module. **Uninstall Companion** moves only the marker-verified per-user `Motionpaper.saver` bundle to Trash and removes Motionpaper's staged compatibility file. It does not delete source videos or alter the selected macOS wallpaper.

If the same destination already contains an unrecognized bundle, stop rather than deleting it silently. The app should only replace a companion it can identify as its own.

## Media and privacy

The system screen-saver host cannot reuse Motionpaper's live renderer or its access to a video elsewhere on disk. When the companion is installed, Motionpaper stages the selected all-displays item as a local compatibility file at:

```text
~/Library/Application Support/Motionpaper/Lock Screen/current.mov
```

For imported videos, Motionpaper first attempts a space-efficient hard link and falls back to a full copy when the source is on another volume. For built-in and saved custom gradients, it locally renders one exact, seamless loop from the canonical scene graph into a silent movie; saved gradient speed controls that loop's duration. Copying and rendering run serially in the background, rapid changes commit only the newest result, and an unchanged rendered definition reuses its validated staged movie. The saver constructs a composition from only the staged video track, so source audio is never decoded. It does not upload media, fetch remote pages, output audio, publish Now Playing metadata, or receive input. Uninstalling the companion removes the staged file without touching an original video or the saved gradient.

A small `current.json` sidecar records either the local video's path, file identity, size, and modification date or a one-way fingerprint of the procedural definition and renderer revision. This lets Motionpaper avoid unnecessary multi-gigabyte copies and repeated encodes without mistaking different content for the current item. It never leaves the Mac and is removed on uninstall.

Video files on removable volumes or cloud-provider placeholders must be locally available while Motionpaper prepares the compatibility file. Once staging completes, the original path is not needed at lock time. A full copy is independent; a hard link shares the same underlying file data, so an in-place edit is reflected in both links. If no valid staged file is present, the saver uses its built-in fallback rather than repeatedly prompting, displaying black, or blocking the lock screen.

The v1.1.0 community release is ad-hoc signed and not notarized. macOS may require separate approval for the copied plug-in under **System Settings → Privacy & Security**. Do not disable Gatekeeper, remove quarantine recursively, or weaken system security to load it.

## Manual test procedure

Perform this test only after reviewing the system-change section above:

1. In Motionpaper, open **Lock Screen — Experimental**.
2. Choose **Install Companion** and confirm that the app reports the per-user destination.
3. Open System Settings and select Motionpaper under **Wallpaper → Screen Saver**.
4. Use the system Preview control first. Confirm on the main display that animation is silent and exits immediately on input. Treat secondary-display rendering as a separate, unverified result on macOS 26.
5. Save work, then choose **Start Selected Screen Saver** in Motionpaper. This starts the selected saver through Apple's system engine; it does not change the password requirement.
6. Record whether animation remains visible before and while the authentication UI appears. Do not include a visible password or private notification content in a bug-report recording.
7. Unlock, then test Control–Command–Q separately. Record the current system wallpaper appearing on this path as a Tahoe composition result, not as proof that the explicit screen-saver path failed.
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
- For the ad-hoc-signed v1.1.0 binary, attempt the preview once, then check **System Settings → Privacy & Security** for an explicit approval option. Never disable Gatekeeper globally.

### Preview is duplicated, a secondary display is black, or old instances linger

These are reported macOS 26 legacy-saver host failures, not supported behavior. Select another screen saver, preview it and exit, then quit and reopen System Settings before reselecting Motionpaper. If the host remains stuck, reboot. Do not repeatedly install copies or use private process-killing workarounds. See the [macOS 26 Screen Saver issues thread](https://developer.apple.com/forums/thread/787444) acknowledged by Apple Developer Technical Support.

### Preview works but Control–Command–Q is static

Use Motionpaper's **Start Selected Screen Saver** action and test Control–Command–Q separately. The latter may continue to show Tahoe's current system wallpaper. The explicit action starts the selected saver, while macOS decides whether and when to require authentication from the user's Lock Screen settings. Report the exact macOS version and which path you tested.

For a local video or Motionpaper gradient, you may separately review the [native Tahoe Lock Screen experiment](NATIVE_LOCK_SCREEN.md). It targets the native wallpaper path and is physically validated on one M3 Pro MacBook Pro, while remaining private, experimental, build-gated, and unverified on multi-display Lock Screens. Do not disable SIP, change protected system files, intercept the power button, or install login-window or authentication modifications to work around either path.

### The saver uses the fallback

Return to Motionpaper and confirm that compatibility-media preparation finished. Cloud-only files must be downloaded and removable drives must remain connected until staging completes. A completed full copy does not require the original at lock time.

### Uninstall cannot identify the installed bundle

Do not remove an unfamiliar bundle through Motionpaper. Inspect `~/Library/Screen Savers` in Finder and report the installed bundle's version and signing information.
