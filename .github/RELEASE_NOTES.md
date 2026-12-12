## Install with confidence

Motionpaper @VERSION@ is a Universal macOS app for Apple silicon and Intel. Download both the ZIP and its `.sha256` file, then verify the archive before expanding it:

```sh
shasum -a 256 -c Motionpaper-@VERSION@-macOS-universal.zip.sha256
```

This community build is ad-hoc signed and **not notarized** because the project does not yet have an Apple Developer ID. On first launch, macOS will block it. Open **System Settings → Privacy & Security**, choose **Open Anyway**, review the warning, authenticate, and confirm. Do not disable Gatekeeper or remove quarantine attributes.

## What is new

- Build and save custom live gradients with one to eight color fields, RGB/hex controls, field strength and spread, motion amount, speed, scale, and a repeatable motion seed.
- Start from any of nine immutable built-ins: Aurora, Afterglow, Moon Tide, or the low-light Obsidian, Graphite, Noir, Moonlight, Ember, and Black Glass collection.
- Frame every display independently with Fill/Fit, focal point, and 100–180% scene zoom—including portrait and unusual-aspect-ratio monitors.
- Use the same canonical gradient renderer in the editor, on the desktop, in the screen-saver companion, and in the native Tahoe Lock Screen experiment.
- Generate and reuse exact silent compatibility loops for custom gradients, with cancellation-safe preparation when a wallpaper changes mid-encode.

This release also fixes the oversized radial mask visible on some 4K layouts, preserves linked-display framing during the settings migration, and removes redundant work from paused or completely static gradients.

Motionpaper has two optional Lock Screen integrations. The public-framework screen-saver companion is verified in preview and through Motionpaper's explicit start action, but Tahoe can bypass it during immediate lock. The separate native Aerial route is **private, opt-in, and experimental on macOS 26.5.1 build 25F80**. Repeated direct-lock, Power/Touch ID, lid close/wake, and long-loop behavior are verified on one 2023 14-inch M3 Pro MacBook Pro; multi-display Lock Screen behavior remains unverified. It changes the current user's wallpaper library with guarded backups and no administrator access; its disclosure documents the watchdog-controlled pause, identity-scoped process replacement, and independent verification of a fresh trusted agent plus the committed state. Read [the native disclosure and recovery guide](https://github.com/4luckynikita/motionpaper/blob/v@VERSION@/docs/NATIVE_LOCK_SCREEN.md) and [the screen-saver guide](https://github.com/4luckynikita/motionpaper/blob/v@VERSION@/docs/LOCK_SCREEN.md) before enabling either route.

Core behavior, the companion bundle, both architecture slices, code-signature integrity, and archive checks are validated by the release pipeline.
