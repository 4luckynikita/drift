# Screen saver

Motionpaper includes a screen saver built on Apple's public [`ScreenSaver.framework`](https://developer.apple.com/documentation/screensaver). It plays your current wallpaper when the Mac is idle, and keeps playing behind the password prompt if the screen saver locks the Mac.

It does not run when you lock with Control–Command–Q, the power or Touch ID button, or by closing the lid. On Tahoe those go straight to the lock screen and skip third-party screen savers. For those, Motionpaper sets a still of your wallpaper as the system wallpaper, or you can try the [native lock screen](NATIVE_LOCK_SCREEN.md), which animates on every lock path.

Tested on macOS 26.5.1 and 26.6.2 with one display. Secondary displays are untested.

## Setting it up

1. On Motionpaper's Lock Screen page, choose **Install…**. This copies `Motionpaper.saver` from inside the app to `~/Library/Screen Savers/`. No administrator access is needed.
2. Choose **Open Screen Saver Settings**, pick **Custom**, and choose **Motionpaper** under **Other**.
3. Use **Start Screen Saver** (on the Lock Screen page or in the menu bar) to try it.

Motionpaper doesn't select the screen saver for you and doesn't read or change your password settings.

## How it works

The screen saver runs in a separate macOS process, so it can't use Motionpaper's live renderer or reach videos elsewhere on disk. Instead Motionpaper keeps a copy of the current all-displays wallpaper at:

```text
~/Library/Application Support/Motionpaper/Lock Screen/current.mov
```

For a video this is a hard link to the original when it's on the same volume, and a full copy otherwise. For a gradient, Motionpaper renders one seamless loop to a silent movie. A small `current.json` next to it records what the movie was made from, so Motionpaper only redoes the work when the wallpaper changes. The screen saver plays only the video track, so there's never any sound. If the movie is missing, it shows a built-in animation instead.

Videos on removable drives or in cloud storage need to be available while Motionpaper prepares the copy. After that the original isn't needed.

## Removing it

Pick a different screen saver in System Settings first, then choose **Remove…** on the Lock Screen page. That moves Motionpaper's bundle to the Trash and deletes `current.mov`. Motionpaper only removes a bundle it recognizes as its own. If something else is installed at that path, it leaves it alone and reports it.

## Limits

The screen saver can't animate the FileVault unlock screen, the login window after a restart, or a logged-out user list. macOS controls how the password prompt is drawn over it, and that can change between releases.

macOS 26 has known bugs with legacy screen savers: black secondary displays, duplicate previews, and stuck instances ([Apple Developer Forums thread](https://developer.apple.com/forums/thread/787444)). If you hit one, select a different screen saver, quit System Settings, and select Motionpaper again. Reboot if that doesn't help.

The release build is ad-hoc signed, so macOS may ask you to approve the screen saver in **System Settings → Privacy & Security** the first time.

## Testing it by hand

1. Install the screen saver and select it in System Settings.
2. Use Preview in System Settings. It should be silent and exit on any input.
3. Choose **Start Screen Saver** and check that the animation stays visible when the password prompt appears.
4. Unlock and check that the desktop wallpaper resumes once, with no duplicate windows.
5. Try Control–Command–Q and a lid close separately. Expect the still wallpaper there, not the screen saver.
6. Select another screen saver, choose **Remove…**, and check that `~/Library/Screen Savers/Motionpaper.saver` is gone.

When reporting a problem, include the Mac model, macOS build and display layout.
