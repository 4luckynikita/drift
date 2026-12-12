## Install

Motionpaper @VERSION@ is a Universal macOS app for Apple silicon and Intel. Download the ZIP and its `.sha256` file, then verify the archive before expanding it:

```sh
shasum -a 256 -c Motionpaper-@VERSION@-macOS-universal.zip.sha256
```

This build is ad-hoc signed and **not notarized**, so macOS blocks it on first launch. Open **System Settings → Privacy & Security**, choose **Open Anyway**, and confirm. Don't disable Gatekeeper or strip quarantine attributes.

## What's new

See the [changelog](https://github.com/4luckynikita/motionpaper/blob/v@VERSION@/CHANGELOG.md) for this release.
