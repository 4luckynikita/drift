## Install with confidence

Motionpaper @VERSION@ is a Universal macOS app for Apple silicon and Intel. Download both the ZIP and its `.sha256` file, then verify the archive before expanding it:

```sh
shasum -a 256 -c Motionpaper-@VERSION@-macOS-universal.zip.sha256
```

This community build is ad-hoc signed and **not notarized** because the project does not yet have an Apple Developer ID. On first launch, macOS will block it. Open **System Settings → Privacy & Security**, choose **Open Anyway**, review the warning, authenticate, and confirm. Do not disable Gatekeeper or remove quarantine attributes.

The optional Lock Screen companion is **experimental and untested on macOS 26.5.1**, including manual lock, lid wake, and multiple displays. It makes only the disclosed, reversible per-user changes described in [Lock Screen behavior and test instructions](https://github.com/4luckynikita/motionpaper/blob/v@VERSION@/docs/LOCK_SCREEN.md).

Core behavior, the companion bundle, both architecture slices, code-signature integrity, and archive checks are validated by the release pipeline.
