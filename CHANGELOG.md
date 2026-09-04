# Changelog

All notable changes to Motionpaper are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2026-09-04

### Added

- Native menu-bar app and first-run experience for macOS 14 and later.
- Local video library with drag-and-drop import, validation, poster artwork, metadata, and repair of missing file references.
- Shared AVFoundation video decode feeding Metal-backed per-display renderers.
- Silent, continuously looping playback that preserves the last frame across loop seeks and does not register Now Playing media controls.
- Independent Fill/Fit and focal-point configuration for every display, with synchronized same-source playback.
- Persistent display assignments that recover after display rearrangement, hot-plugging, mirroring, rotation, and clamshell changes.
- Automatic, Battery Saver, and Maximum playback profiles.
- Pause and recovery behavior for lock, sleep, wake, Low Power Mode, and thermal pressure, with surfaced decode errors.
- Built-in wallpaper and safe fallback behavior so a media failure never leaves a black desktop.
- Launch-at-login support and persisted library, display, and playback preferences.
- VoiceOver labels and actions, keyboard shortcuts and focus, system contrast adaptation, and Reduce Motion behavior.
- Experimental per-user `Motionpaper.saver` companion, bundled with the app and installed or removed only on explicit request.
- Universal release build support for Apple silicon and Intel Macs.
- Local-only privacy model with no account, analytics, telemetry, or media upload.

[Unreleased]: https://github.com/4luckynikita/motionpaper/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/4luckynikita/motionpaper/releases/tag/v1.0.0
