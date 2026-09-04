# Contributing to Motionpaper

Thanks for helping make Motionpaper better. Contributions of focused fixes, tests, documentation, accessibility improvements, and measured performance work are welcome.

Please read the [Code of Conduct](CODE_OF_CONDUCT.md) before participating. Security issues follow a separate [private reporting process](SECURITY.md) and must not be filed publicly.

## Before opening a pull request

- Search existing issues and pull requests to avoid duplicate work.
- For a substantial feature or architecture change, open a feature request first. That keeps implementation effort aligned with Motionpaper's deliberately narrow scope.
- Keep user media local and silent. A change must not add telemetry, advertising, media upload, automatic remote content, audio output, or Now Playing integration.
- Treat multi-display behavior, accessibility, and energy use as product requirements, not follow-up polish.

## Development setup

Requirements:

- macOS 14 or later
- A current Xcode installation that can target macOS 14
- Xcode command-line tools
- Git and Make

Clone and build:

```sh
git clone https://github.com/4luckynikita/motionpaper.git
cd motionpaper
make build
open build/Release/Motionpaper.app
```

Run formatting checks, tests, and bundle verification before submitting:

```sh
make lint
make test
make verify
```

Open `Package.swift` when working in Xcode. `make release` assembles the local distribution artifact, but contributors do not need a Developer ID identity to build and test locally. Do not add team IDs, signing identities, or release credentials in a pull request.

## Development workflow

1. Create a focused branch from `main`.
2. Make the smallest coherent change that solves the issue.
3. Add or update tests for observable behavior.
4. Run `make test` and manually verify the affected desktop behavior.
5. Update documentation and `CHANGELOG.md` when users will notice the change.
6. Open a pull request using the repository template.

Use clear, imperative commit subjects such as `Fix display assignment after mirror changes`. Keep refactors separate from behavior changes where practical. Do not rewrite or format unrelated files.

## Engineering expectations

### Wallpaper behavior

- Preserve the user's configured macOS wallpaper; Motionpaper is a reversible overlay.
- Wallpaper windows must stay below desktop icons and normal application windows.
- They must never take focus or intercept pointer and keyboard input.
- Use the full `NSScreen.frame`, not `visibleFrame`.
- Key display assignments by a persistent display identifier, not array order.
- The same source on several displays must use independent geometry without becoming a spanned canvas.

Test display-related changes with at least the built-in panel and one external display when hardware is available. Include portrait, mirroring, rearrangement, disconnect/reconnect, Spaces, Show Desktop, Stage Manager, and full-screen applications when relevant. If you cannot exercise a configuration, say so in the pull request.

### Playback and performance

- Audio tracks must remain disabled; never register MediaPlayer or remote-command state.
- Avoid a decoder per display when displays share a source.
- Stop decode and display-link work when playback is paused or the session is inactive.
- Keep render-source swaps transactional: do not tear down a working wallpaper before a new source is ready.
- Handle corrupt, removed, and temporarily unavailable media without a black desktop or crash.

Performance pull requests should include the source resolution/frame rate, display setup, Mac model, macOS version, power source, measurement method, and before/after results. Avoid optimization claims based on Debug builds.

### Lock Screen integrations

Changes to `Motionpaper.saver` or the private native Aerial route need extra care:

- Keep installation per-user and explicitly initiated.
- Do not request administrator access, alter SIP, inject into `loginwindow`, install a daemon, or modify authentication components.
- Preserve a complete uninstall path.
- Keep the feature labeled experimental and document the exact macOS version and lock path tested.
- Never represent FileVault unlock, cold boot, or logged-out login as supported.
- Keep native activation fail-closed by exact OS version. Test its filesystem logic only against isolated roots; never point automated tests at a developer's live wallpaper library.
- Treat the ownership receipt, hashes, original-file backups, atomic transaction, newer-choice preservation, and fresh trusted-agent identity plus committed-state verification as required safety invariants.

See [docs/LOCK_SCREEN.md](docs/LOCK_SCREEN.md) for the screen-saver boundary and [docs/NATIVE_LOCK_SCREEN.md](docs/NATIVE_LOCK_SCREEN.md) for every native path, transaction rule, and recovery step.

### Accessibility and privacy

- Give interactive controls meaningful accessibility labels and values.
- Support keyboard navigation, Reduce Motion, Increase Contrast, and Reduce Transparency.
- Do not convey state by color alone.
- Never include a contributor's wallpaper file, full local path, username, device serial number, or other private machine data in fixtures, screenshots, logs, or issues.
- Use synthetic or clearly licensed media for tests and documentation.

## Tests

Unit tests should cover pure state and geometry logic, including:

- Aspect-fill/fit transforms and focal points
- Stable display assignment and inheritance
- Preference migration and corrupt-state recovery
- Playback-policy decisions
- Media validation and failure transitions

Integration tests should cover lifecycle boundaries such as display changes, pause/resume, lock/wake notifications, and transactional source replacement. UI changes need keyboard and VoiceOver inspection in addition to visual review.

Manual verification remains necessary for desktop window level, Mission Control, full-screen Spaces, ProMotion, Now Playing exclusion, hardware decoding, and the screen-saver host.

## Dependencies

Motionpaper favors Apple frameworks and a small dependency surface. A new dependency must have a compatible license, a clear maintenance history, and a concrete benefit that cannot reasonably be achieved with platform APIs. Describe that tradeoff in the pull request and commit any required attribution.

## Pull request review

Maintainers may ask for changes when a contribution broadens background privileges, network access, filesystem mutation, power use, or supported input types. Approval for one contribution does not imply a commitment to support adjacent features.

By contributing, you agree that your contribution is licensed under the repository's [MIT License](LICENSE).
