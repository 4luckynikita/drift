# Native Lock Screen Integration

> **Experimental and private.** Tested on macOS Tahoe 26.5.1 (build 25F80) and 26.6.2 (build 25G83): Control–Command–Q, Power/Touch ID, and lid close/wake animate on a 2023 14-inch M3 Pro MacBook Pro. Other Tahoe builds can try it after a warning. Motionpaper's native integration changes undocumented files in the signed-in user's wallpaper library.

This document describes Motionpaper's optional native Aerial experiment. It is separate from the public [`ScreenSaver.framework`](https://developer.apple.com/documentation/screensaver) companion described in [LOCK_SCREEN.md](LOCK_SCREEN.md).

## Why there are two integrations

On Tahoe, locking the session immediately does not necessarily start the selected third-party screen saver. macOS may instead compose the Lock Screen over the current system wallpaper. That is why Motionpaper's screen-saver preview and **Start Screen Saver** action can work while Control–Command–Q still shows a static or black background.

The native experiment targets that other path. It registers a prepared Motionpaper video as a per-user Aerial asset and selects it through the same private wallpaper-store shape used by Apple's linked dynamic wallpapers. `WallpaperAgent` and Apple's Aerial extension remain responsible for rendering the desktop and Lock Screen surfaces. Motionpaper does not draw over the password field, replace authentication UI, or intercept the lock shortcut or power button.

This mechanism is inferred from the on-disk format and independent open-source research. Apple does not document it as an API, does not promise compatibility, and may change or remove it in any macOS update.

## Scope and requirements

The native path is deliberately opt-in and should be offered only when all of the following are true:

- The Mac is running macOS Tahoe. Builds `25F80` (26.5.1) and `25G83` (26.6.2) are tested; other Tahoe builds show an "untested" warning but may activate. On every build, activation still fails closed if the manifest or wallpaper store is not shaped as expected, and nothing is written before the originals are backed up. Earlier macOS versions cannot activate; an existing installation can always be restored.
- The selected imported video, built-in Motionpaper scene, or saved custom gradient can be prepared as a compatible Aerial movie.
- The user's Aerial manifest and wallpaper store are present, regular files, and structurally valid.
- There is enough free space for the prepared movie, the installed copy, a PNG preview, and backups.
- The user accepts that enabling the feature changes the actual macOS wallpaper selection for all displays and Spaces.

The system-facing asset is always video-only. Imported movies are transcoded; Motionpaper renders built-in scenes and saved custom gradients into the same compatibility format before registration.

## Exact per-user changes

Motionpaper writes native-integration state only inside the signed-in user's home directory. It may read an imported source video from the location the user selected, including an external volume. `~` below means that user's home directory.

### Motionpaper-owned working data

```text
~/Library/Application Support/Motionpaper/Native Lock Screen/
├── Backups/
│   ├── entries.original.json
│   ├── Index.original.plist
│   ├── ownership.json
│   ├── .lifecycle.lock
│   └── .transaction*        # present only while committing or recovering
└── Prepared/
    ├── Motionpaper-Aerial-<uuid>.mov / .png
    └── .motionpaper-<uuid>.encoding.mov / .preview.png
```

- `entries.original.json` and `Index.original.plist` preserve the pre-integration manifest and wallpaper store for guarded recovery.
- `ownership.json` records Motionpaper's installation identifier, asset identifier, filenames, SHA-256 media hashes, and a one-way fingerprint of the Motionpaper source configuration. Motionpaper uses it to distinguish its own files from unrelated or user-modified data and to finish a missed native-copy update after relaunch.
- `.lifecycle.lock` serializes install, status, and restore operations across Motionpaper processes. Transaction workspaces contain only temporary rollback snapshots and are ownership-marked. Unmarked, ownership-safe workspaces are reclaimed after completion or ordinary interruption; a workspace marked after rollback failure is preserved for manual diagnosis.
- `Prepared` holds temporary media only until a validated copy has been installed. Motionpaper removes completed files immediately and reclaims recognized files older than one day after a crash; unrelated files are ignored.
- The original-file backups and ownership receipt persist only while the native integration is active. A successful disable removes those files after owned data and, when safe, the previous wallpaper selection have been restored. The empty working directories and small `.lifecycle.lock` may remain.

### Apple per-user wallpaper data

```text
~/Library/Application Support/com.apple.wallpaper/
├── aerials/
│   ├── manifest/entries.json
│   ├── videos/<MOTIONPAPER-ASSET-UUID>.mov
│   └── thumbnails/<MOTIONPAPER-ASSET-UUID>.png
└── Store/Index.plist
```

Motionpaper makes these scoped changes:

1. It adds one Motionpaper-owned category, subcategory, and asset to `aerials/manifest/entries.json`. The asset includes the current Motionpaper wallpaper's display title. Existing Apple and third-party entries are preserved.
2. It installs the prepared, video-only HEVC movie and its PNG preview under a fresh asset UUID. A fresh UUID avoids stale `WallpaperAgent` caches when the selected video changes.
3. It changes the `AllSpacesAndDisplays` and `SystemDefault` selections in `Store/Index.plist` to a private `Type = linked` entry whose provider is `com.apple.wallpaper.choice.aerials` and whose configuration names that asset UUID. On the audited Tahoe schema, those primary nodes contain both the desktop and Idle/screen-saver choices, so the currently selected screen saver is temporarily replaced too.
4. It clears per-display and per-Space wallpaper overrides while the linked selection is active. This is what makes one native asset apply globally, but it also means any existing per-display or per-Space macOS wallpaper choices are temporarily replaced.
5. During activation and restore, it launches an independent watchdog, briefly sends `SIGSTOP` to the current user's `WallpaperAgent` and `WallpaperAerialsExtension`, commits while they cannot flush stale state, then sends `SIGKILL` only to those frozen identities and makes a non-forcing request for `WallpaperAgent` to run. The watchdog owns the cleanup path and service lock, so it still performs that cleanup if Motionpaper exits or crashes during the write. Motionpaper reports success only after independently verifying a different trusted agent and the expected committed state; a demand-driven respawn is accepted. A short wallpaper flash is possible. No executable is modified.
6. After activation, Motionpaper does not observe lock-state events, intercept lock input, or restart wallpaper processes during lock and unlock. macOS owns the selected Aerial's presentation lifecycle.
7. While the native selection remains active, changing Motionpaper's all-display wallpaper automatically prepares and installs a fresh native copy. A source fingerprint lets Motionpaper resume that synchronization after relaunch without re-encoding an already-current copy every time. The automatic update uses the same validation, free-space, transaction, and fresh-agent plus committed-state checks and stops if macOS now contains a newer wallpaper or per-display override.

The native integration therefore changes the real system wallpaper underneath Motionpaper's desktop windows. While it is active, quitting Motionpaper may reveal the registered Aerial rather than the wallpaper that was selected before activation.

## Prepared media

The Aerial renderer is stricter than normal AVFoundation playback. Motionpaper prepares and validates a separate movie before touching the live wallpaper files. The prepared asset is expected to be:

- A `.mov` file containing exactly one HEVC Main 10 video track
- Free of audio tracks and protected content
- Seekable from a key frame at the beginning, with frequent later key frames
- Free of reordered frames in Motionpaper's conservative compatibility profile
- Encoded with a base and enhancement temporal layer, including the `tscl` and `tsas` sample metadata Apple's Aerial player uses while ramping playback up and down
- Accompanied by one valid, non-empty PNG preview

These restrictions are an empirical compatibility profile, not a format specification published by Apple. A video that plays correctly in Motionpaper can still be rejected for the native experiment. The original source file is never modified.

For a procedural source, Motionpaper renders exactly one mathematical loop from the same canonical graph used by the desktop and app preview. The saved gradient speed changes the encoded loop duration; the desktop-wide playback-speed preference is intentionally not baked into the system asset. Changing the definition produces a new source fingerprint and a freshly validated native copy.

The temporal-layer check is required for lifecycle safety, not visual quality. On the audited Tahoe build, a movie without that metadata can play on the first lock, fail when the session unlocks, and leave Apple's Aerial player unable to start on later locks. Motionpaper inspects every compressed output sample and refuses activation unless the complete hierarchy is present.

Before encoding, Motionpaper makes a conservative free-space estimate from the video's dimensions, frame rate, and duration. After encoding, it checks the exact prepared size plus the existing installation, transaction snapshots, rollback headroom, and a 256 MB reserve before touching the live files. Restore performs the corresponding snapshot-and-rollback capacity check. An encode or capacity failure occurs before the live manifest or wallpaper store is changed.

## Transaction and ownership rules

Native integration must fail closed. The filesystem operation follows these invariants:

1. Validate all source and destination paths, reject symbolic links or unexpected file types, and parse the current manifest and store.
2. Preserve the original manifest and store before the first live mutation.
3. Write an ownership receipt before changing Apple's per-user data, then stage media and validated replacements.
4. Replace files atomically. If a filesystem step fails before commit, attempt to roll back every path involved in that operation. If rollback itself cannot complete, preserve the receipt and marked transaction workspace and report the combined failure instead of claiming recovery.
5. Never overwrite a manifest entry, media file, or backup that Motionpaper cannot prove it owns.
6. On a wallpaper change, mint a new asset UUID and remove only the superseded, hash-verified Motionpaper media.

An interrupted operation may be reported as **Needs Repair** on the next launch. Do not delete the backup directory in that state; it is the evidence Motionpaper needs to recover safely.

The transaction and fault-injection suite models filesystem errors and process interruption. It does not establish crash-consistent persistence across sudden power loss, so that stronger guarantee is not claimed.

After commit, Motionpaper ends the pause and independently requires both a fresh trusted `WallpaperAgent` (excluding the frozen identities) and the expected committed native state. A non-clean watchdog result is logged as a warning if those authoritative checks pass. Failure of either authoritative check leaves a receipt-backed, recoverable installation rather than silently reverting files while a wallpaper process may be reading them. Refresh status, then use Re-enable or Restore Previous Wallpaper.

## Disable and restore behavior

Use Motionpaper's native Lock Screen disable or restore action before deleting the app.

- If the current wallpaper store still points to Motionpaper's recorded asset, Motionpaper restores the wallpaper nodes saved on the first activation, including those display and Space selections. Update and Re-enable retain that original baseline. If you explicitly Re-enable after choosing a newer macOS wallpaper, that choice is replaced and does not become the restore point.
- If you selected a different wallpaper after enabling the experiment, Motionpaper leaves that newer selection alone instead of overwriting it with a stale backup.
- If one private wallpaper node contains both Motionpaper and a newer choice, Motionpaper cannot safely merge that undocumented structure. Restore stops without changing any files; select one normal macOS wallpaper on every display and Space, then retry.
- Motionpaper removes only manifest entries tagged with its installation identifier and only media whose path and SHA-256 hash match its ownership receipt.
- If ownership metadata, backups, or installed media conflict, Motionpaper stops and reports the conflict. It does not guess which files are safe to delete.

The screen-saver companion's installation is independent. Disabling the native experiment does not uninstall `~/Library/Screen Savers/Motionpaper.saver` or remove its staged `Lock Screen/current.mov` compatibility file. Native enable does replace Tahoe's selected screen-saver node while active, however, so you may need to select Motionpaper (or another saver) again in System Settings after switching routes or restoring. Uninstall the companion separately if you no longer want its files.

## Recovery

If the wallpaper becomes grey, black, stale, or absent:

1. Do not disable SIP, turn off authenticated-root protection, change authorization rules, or replace files under `/System`.
2. If System Settings still works, select a non-Motionpaper wallpaper. Then reopen Motionpaper and disable the native integration. Motionpaper will preserve the newer manual choice while removing data it can prove it owns.
3. If Motionpaper reports **Needs Repair** and offers Restore Previous Wallpaper, keep `Native Lock Screen/Backups` intact and use that action. If no Restore action is offered, Motionpaper lacks enough verified ownership metadata to mutate the files safely; preserve the folder, export diagnostics from Settings, and file an issue instead of deleting anything manually.
4. If the wallpaper picker is stale after a successful restore, log out and back in. Restarting the current user's wallpaper agent may also refresh it, but save work first because the desktop can flash.
5. If neither Motionpaper nor System Settings can restore the wallpaper, preserve the backup directory and open an issue with the macOS build number and Motionpaper diagnostics. Do not publish a personal source video or a backup that contains private local paths.

Avoid manually copying an old `Index.plist` over a newer one unless you have reviewed both files and accept losing wallpaper changes made since activation. The guarded application restore is safer because it restores only when the current selection still belongs to Motionpaper.

## What this does not change

The native experiment does **not**:

- Request administrator or root access
- Disable or modify System Integrity Protection, authenticated root, the signed system volume, FileVault, Gatekeeper, or Secure Boot
- Write to `/System`, `/Library`, another user's home directory, or firmware
- Patch or inject code into `loginwindow`, `LoginUI`, `WindowServer`, or an authentication process
- Install a PAM module, authorization plug-in, kernel extension, driver, launch daemon, or privileged helper
- Intercept Control–Command–Q, Touch ID, the power button, passwords, or keystrokes
- Render source audio, register Now Playing metadata, upload media, or require a network connection

Those boundaries are intentional. Authentication and system-integrity modifications would create disproportionate lockout and security risks for a cosmetic feature.

## Platform limitations

- **Direct lock is verified on one target Mac.** Repeated Control–Command–Q and Power/Touch ID locks animate on the audited 2023 14-inch M3 Pro MacBook Pro, but private behavior can still differ on other hardware or builds.
- **Lid close/wake is verified on one target Mac.** Repeated close, wake, and relock cycles animate on that same machine; macOS may still cache a still, delay animation, or choose another transition elsewhere.
- **Multiple displays remain unverified on the Lock Screen.** Apple's linked wallpaper should give each display its own native surface, but macOS owns that composition. Do not infer Lock Screen support from Motionpaper's desktop renderer.
- **FileVault and cold boot are unsupported.** Before the user unlocks an encrypted volume and a user session exists, the per-user files above are unavailable.
- **Logged-out and user-selection screens are unsupported.** The integration belongs to one signed-in user session.
- **macOS can drop it, and Motionpaper puts it back.** macOS periodically re-extracts its Aerial catalog (`aerials/manifest.tar`), which rewrites `entries.json` without Motionpaper's entry and then purges the orphaned video, while the wallpaper store still selects it. On 26.6.2 this happened weeks after the OS update, not during it. Motionpaper checks the catalog file once a minute and at launch; when it finds exactly that state (receipt, backups, and generated selection intact, no Motionpaper entries in the manifest) it reinstalls the current wallpaper with the original backups untouched. Any other damaged state is left for the user to repair or restore.
- **OS updates can break it.** A private schema, provider behavior, cache rule, or media requirement can change without deprecation or notice. The structural checks refuse to write to files they don't recognize, and restore remains available.
- **The screen-saver companion remains the fallback.** It uses a public framework and can show an exact staged copy of the selected Motionpaper gradient or video, but immediate locking may still choose the native wallpaper instead of starting that saver.

When testing a candidate build, exercise at least three consecutive lock/unlock cycles before restoring the original setup, then leave one lock active beyond the source movie's duration. Test Control–Command–Q, the power/Touch ID button, lid close/wake, and **Start Screen Saver** independently; one successful first lock is not sufficient validation.

## Research and security references

Apple documents the user-visible Lock Screen behavior, but not this Aerial registration format:

- [Lock the screen of your Mac — Apple Support](https://support.apple.com/guide/mac-help/mchl8e8b6a34/mac)
- [HEVC temporal-level sample metadata — Core Media](https://developer.apple.com/documentation/coremedia/kcmsampleattachmentkey_hevctemporallevelinfo)
- [HEVC temporal sub-layer access metadata — Core Media](https://developer.apple.com/documentation/coremedia/kcmsampleattachmentkey_hevctemporalsublayeraccess)
- [Base-layer frame-rate encoder property — VideoToolbox](https://developer.apple.com/documentation/videotoolbox/kvtcompressionpropertykey_baselayerframerate)
- [System Integrity Protection — Apple Platform Security](https://support.apple.com/guide/security/system-integrity-protection-secb7ea06b49/web)
- [Signed system volume security — Apple Platform Security](https://support.apple.com/guide/security/signed-system-volume-security-secd698747c9/web)

The private file shape and renderer requirements were cross-checked against independent open-source implementations. These are research references, not Apple guarantees:

- [CaveWall `SystemAerialRegistrar.swift`](https://github.com/Vahsir7/cavewall/blob/109fa171379f819848d62199249b47c7ec1b75cb/CaveWall/SystemAerialRegistrar.swift)
- [LivePaper `AerialsInjector.swift`](https://github.com/Raunik2/LivePaper/blob/552d6c68266be4c6f3436c27464764627d084c2c/Sources/AerialsInjector.swift)
- [Phosphene private wallpaper-extension research](https://github.com/kageroumado/phosphene/tree/8b5bd57c1450eda74cf2ec6ceaae2e586cfdfcd6)

Motionpaper's implementation should be evaluated against each supported macOS build rather than assuming that another project's result transfers unchanged.
