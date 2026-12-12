# Contributing

Bug fixes and focused improvements are welcome. For anything larger, open an issue first so we can agree on scope.

## Build and test

Requires macOS 14 or later and a current Xcode.

```sh
make build    # build/Release/Motionpaper.app
make test     # unit tests
make lint     # swift-format and shell syntax
make verify   # build, then validate both architectures and the screen-saver bundle
```

You can also open `Package.swift` in Xcode.

## Ground rules

- Media stays local and silent: no telemetry, uploads, remote content, audio output, or Now Playing registration.
- Wallpaper windows sit below desktop icons, never take focus, and cover the full `NSScreen.frame`.
- Displays sharing a source share one decoder; paused or inactive sessions do no decode or render work.
- Lock Screen code stays per-user and explicitly initiated, with a complete uninstall path. Tests for it use isolated folders, never the live wallpaper library.
- Update `CHANGELOG.md` for changes users will notice.

By contributing, you agree your contribution is licensed under the [MIT License](LICENSE).
