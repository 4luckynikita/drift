# Privacy

Drift runs entirely on your Mac. It has no account, no server, no analytics and no ads, and it never sends your videos, settings or anything about how you use it anywhere.

## What it stores

Drift's own data is under `~/Library/Application Support/Motionpaper/` (the folder kept the app's original name, so existing settings carry over):

- `state.json`: your library (references to the videos you imported, your custom gradients), per-display settings, and preferences.
- `System Wallpaper/`: one PNG still per display, used as the macOS wallpaper when "Show your wallpaper on the lock screen" is on (the default).
- `Videos/`: copies of Apple Aerials you added to the library. Removing one from the library deletes its copy.
- `Lock Screen/`: only if you install the screen saver. It holds `current.mov`, a copy or hard link of the current wallpaper that the screen saver plays, and a small `current.json` describing it.
- `Native Lock Screen/`: only if you turn on the native lock screen. See below.

Videos you import yourself stay where they are. Drift stores a bookmark to them, and removing one from the library doesn't delete the file. Thumbnails are kept in memory only.

When the screen saver and the native lock screen both need the same gradient rendered as a movie, Drift briefly keeps that movie in your user's temporary folder so it doesn't render it twice.

## Native lock screen

This option is off unless you turn it on. When it's on, Drift writes to Apple's per-user wallpaper files:

```text
~/Library/Application Support/com.apple.wallpaper/aerials/manifest/entries.json
~/Library/Application Support/com.apple.wallpaper/aerials/videos/<asset-uuid>.mov
~/Library/Application Support/com.apple.wallpaper/aerials/thumbnails/<asset-uuid>.png
~/Library/Application Support/com.apple.wallpaper/Store/Index.plist
```

It adds a video, a preview image and a manifest entry with your wallpaper's title, and selects it as the wallpaper for all displays and Spaces. Before the first change it backs up `entries.json` and `Index.plist` to `Native Lock Screen/Backups/`, along with a receipt listing what it added (IDs, filenames and SHA-256 hashes). Those backups can contain your earlier wallpaper choices and file paths, so treat them as private. After writing, Drift restarts `WallpaperAgent` and `WallpaperAerialsExtension` so they pick up the change. Restore puts back your previous wallpaper unless you've since picked a different one, removes only what Drift added, and then deletes the backups. [NATIVE_LOCK_SCREEN.md](NATIVE_LOCK_SCREEN.md) has the details.

## What it looks at

Drift watches display layout, screen sleep, lock and unlock, Low Power Mode, thermal pressure and the Reduce Motion setting, so it can place windows and pause playback. None of it is sent anywhere.

It doesn't need administrator access, Accessibility, Screen Recording, Input Monitoring, the camera or the microphone. Nothing it does touches passwords or how you log in.

## Diagnostics

**Export Diagnostics** in Settings saves a text file with your display names and sizes, playback status and recent errors. Error messages can include file paths. Nothing is sent automatically. Read the file before attaching it to a public issue and remove anything you don't want to share.

## Network

Drift doesn't use the network. Links to GitHub open in your browser.

## Removing it

1. If the Lock Screen page shows the native lock screen as installed or needing attention, use **Restore Previous Wallpaper…** first and make sure it succeeds. It needs the backups in that `Motionpaper` folder to clean up safely. If Restore fails or isn't offered, stop here and don't delete the folder; see [NATIVE_LOCK_SCREEN.md](NATIVE_LOCK_SCREEN.md#if-something-goes-wrong).
2. Uninstall the screen saver from the Lock Screen page if you installed it.
3. Turn off **Open at login** in Settings, quit, and move the app to the Trash.
4. Pick a different wallpaper in System Settings, since the current one is a still from the `Motionpaper` folder.
5. Delete `~/Library/Application Support/Motionpaper`.

Your own videos are never deleted.

Security issues: see [SECURITY.md](../SECURITY.md).
