# Native lock screen

> **Experimental.** This edits undocumented wallpaper files in your user folder. Tested on macOS 26.5.1 (25F80) and 26.6.2 (25G83) on a 2023 14-inch M3 Pro MacBook Pro, where Control–Command–Q, the power/Touch ID button and lid close all animate. Other Tahoe builds show a warning but can try it.

## Why it exists

On Tahoe, locking with Control–Command–Q, the power button or the lid doesn't start the screen saver. The lock screen just draws the current system wallpaper. The [screen saver](LOCK_SCREEN.md) can't help there, so this option makes your wallpaper one of macOS's own Aerial wallpapers instead. `WallpaperAgent` and Apple's Aerial extension then play it on the desktop and lock screen like any other Aerial. Motionpaper never draws over the lock screen or touches the password prompt.

None of this is a public API. The file format was worked out from the files on disk and from other open-source projects (listed at the end), and any macOS update can change it.

## What it changes

Everything is inside your home folder.

Apple's files:

```text
~/Library/Application Support/com.apple.wallpaper/
├── aerials/
│   ├── manifest/entries.json
│   ├── videos/<ASSET-UUID>.mov
│   └── thumbnails/<ASSET-UUID>.png
└── Store/Index.plist
```

1. `entries.json` gets one Motionpaper category, subcategory and asset, named after your wallpaper. Every other entry is kept.
2. The video and preview are installed under a fresh UUID each time. A new UUID stops `WallpaperAgent` from showing a cached old version.
3. In `Index.plist`, the `AllSpacesAndDisplays` and `SystemDefault` selections are changed to a linked Aerial pointing at that UUID, and per-display and per-Space overrides are cleared. This replaces your current wallpaper on every display and Space, and the selected screen saver too, since Tahoe stores both in those entries.
4. Motionpaper then kills `WallpaperAgent` and `WallpaperAerialsExtension` and asks launchd to start the agent again. Without the restart, the agent saves its old in-memory selection over the new file. The desktop may flash once.

Motionpaper's own files:

```text
~/Library/Application Support/Motionpaper/Native Lock Screen/
├── Backups/
│   ├── entries.original.json   # entries.json before the first change
│   ├── Index.original.plist    # Index.plist before the first change
│   ├── ownership.json          # receipt: IDs, filenames, SHA-256 hashes, source fingerprint
│   ├── .lifecycle.lock         # stops two Motionpaper processes working at once
│   └── .staging-<UUID>         # only while a file is being written
└── Prepared/                   # the encoded movie, until it's installed
```

The backups and receipt exist only while the option is on. A successful restore deletes them.

While it's on, changing the all-displays wallpaper in Motionpaper prepares and installs a new copy automatically, unless you've since picked a different wallpaper in System Settings. Quitting Motionpaper shows the Aerial, not the wallpaper you had before.

## How changes are made safely

- Nothing is written until the current files have been parsed, symlinks rejected, and the originals backed up.
- The receipt is written before Apple's files are touched. Motionpaper only changes or deletes entries and media it can match against the receipt (by installation ID and SHA-256). Anything else is left alone and reported as a conflict.
- If writing fails partway, the original bytes of every file it touched are put back and any copied media is deleted.
- After the restart, Motionpaper waits for the agent to keep the new selection for a full second. Only then does it delete the asset it replaced (on update) or the backups and receipt (on restore). If the agent brings back the old selection in that window, everything needed to undo it is still there.
- An interrupted operation shows up as **Needs attention** on the next launch. Re-enable or Restore can usually finish it. Don't delete the Backups folder in that state.

The tests simulate failures at each step and process interruption. They don't cover sudden power loss.

## The video

Apple's Aerial player is pickier than normal playback, so Motionpaper encodes a separate copy and checks it before installing anything. It must be a `.mov` with exactly one HEVC Main 10 video track, no audio, a key frame at the start and frequent ones after, no reordered frames, and base and enhancement temporal layers with `tscl`/`tsas` sample metadata. Without that metadata, the video can play on the first lock and then fail after unlocking, leaving the Aerial player unable to start on later locks. Motionpaper checks every sample and refuses to install a file without it. There's also a PNG preview.

These rules come from testing, not from a published spec. A video that plays fine on the desktop can still be rejected. Your original file is never modified.

Gradients are rendered as one seamless loop at their saved speed. The desktop-wide Speed setting isn't baked in.

Before encoding, Motionpaper estimates the space needed from the video's size, frame rate and length. After encoding it checks for the size of the movie and preview plus 256 MiB before changing Apple's files.

## Turning it off

Use **Restore Previous Wallpaper…** on the Lock Screen page before deleting the app.

- If the wallpaper is still Motionpaper's, the wallpaper (and display and Space choices) from before the first activation is put back.
- If you picked a different wallpaper since, that choice is kept.
- If one display or Space has Motionpaper's wallpaper and another has a newer choice inside the same entry, Motionpaper can't safely untangle it and stops without changing anything. Pick one normal wallpaper everywhere in System Settings, then try again.

The screen saver is separate. Restoring doesn't uninstall it, but you may need to select it again in System Settings, since turning this on replaced the screen saver choice.

## If something goes wrong

If the wallpaper turns gray, black or stale:

1. Pick a normal wallpaper in System Settings, then use Restore in Motionpaper. It keeps your new choice and removes only its own files.
2. If Motionpaper says **Needs attention**, use Restore Previous Wallpaper and leave the Backups folder alone.
3. If no Restore button is offered, Motionpaper found files it can't prove are its own and won't touch them. Keep the Backups folder, export diagnostics from Settings, and open an issue rather than deleting anything by hand.
4. If the wallpaper picker looks stale after restoring, log out and back in.
5. If nothing works, keep the Backups folder and open an issue with your macOS build. Don't attach the backups publicly, since they contain file paths.

Don't copy an old `Index.plist` over the current one by hand unless you're fine losing wallpaper changes made since.

Never disable SIP or edit anything under `/System` to fix this. The feature doesn't need administrator access, doesn't change `loginwindow` or anything involved in authentication, and doesn't intercept the lock shortcut, the power button or Touch ID.

## Limits

- It has been tested on one Mac (the one listed at the top). Other hardware may behave differently.
- Multiple displays on the lock screen are untested.
- The FileVault unlock screen, the login window after a restart, and the logged-out user list can't be animated. The files live in your user folder, which isn't available yet at those points.
- macOS drops the entry now and then. It occasionally rebuilds `entries.json` from its own Aerial catalog, which removes Motionpaper's entry and deletes the video while the wallpaper setting still points at it. On 26.6.2 this happened weeks after an update. Motionpaper checks once a minute and at launch, and when it sees exactly that state it tries to install the current wallpaper again. Any other damage is left for you to restore.
- A macOS update can break it. If the files no longer look as expected, Motionpaper won't write to them. Restore stays available.

To test a build, lock and unlock at least three times in a row with each method (Control–Command–Q, power button, lid), and leave it locked past the end of one loop.

## References

Apple documents the lock screen behavior and the HEVC metadata, but not the Aerial file format:

- [Lock the screen of your Mac](https://support.apple.com/guide/mac-help/mchl8e8b6a34/mac)
- [HEVC temporal level info](https://developer.apple.com/documentation/coremedia/kcmsampleattachmentkey_hevctemporallevelinfo), [HEVC temporal sub-layer access](https://developer.apple.com/documentation/coremedia/kcmsampleattachmentkey_hevctemporalsublayeraccess), [base layer frame rate](https://developer.apple.com/documentation/videotoolbox/kvtcompressionpropertykey_baselayerframerate)

Open-source projects that use the same files:

- [CaveWall `SystemAerialRegistrar.swift`](https://github.com/Vahsir7/cavewall/blob/109fa171379f819848d62199249b47c7ec1b75cb/CaveWall/SystemAerialRegistrar.swift)
- [LivePaper `AerialsInjector.swift`](https://github.com/Raunik2/LivePaper/blob/552d6c68266be4c6f3436c27464764627d084c2c/Sources/AerialsInjector.swift)
- [Phosphene](https://github.com/kageroumado/phosphene/tree/8b5bd57c1450eda74cf2ec6ceaae2e586cfdfcd6)
