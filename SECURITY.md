# Security Policy

Motionpaper runs continuously in a signed-in user session and opens user-selected media, so security and privacy reports are taken seriously.

## Supported versions

| Version | Security updates |
| --- | --- |
| 1.x | Supported |
| Earlier or unreleased forks | Not supported |

The latest tagged release is the supported distribution. The `main` branch may contain incomplete changes and is supported only on a best-effort basis.

## Report a vulnerability privately

Do **not** open a public issue, discussion, or pull request for a suspected vulnerability.

Use GitHub's private vulnerability reporting flow:

**[Report a vulnerability privately](https://github.com/4luckynikita/motionpaper/security/advisories/new)**

If that form is unavailable, contact the maintainer through a private contact method listed on the [4luckynikita GitHub profile](https://github.com/4luckynikita) without including exploit details in a public post.

Include as much of the following as is safe:

- A concise description and potential impact
- Motionpaper version or commit
- macOS version, Mac architecture, and relevant display setup
- Reproduction steps or a minimal proof of concept
- Whether the issue affects the app, importer, renderer, release link, screen-saver companion, or native Aerial integration
- Any known mitigations

Do not send personal videos or an unredacted diagnostics bundle. A synthetic reproducer is preferred.

## What to expect

This is an independently maintained open-source project, not a staffed security program or bug bounty. The maintainer will make a best-effort attempt to:

- Acknowledge a complete report within seven days
- Confirm the affected surface and severity
- Keep the reporter informed while a fix is developed
- Coordinate disclosure after a fix is available

Please allow reasonable time for investigation and release before public disclosure. There is no monetary reward program.

## Security boundaries

Motionpaper's intended security model is deliberately limited:

- Media is selected locally and is not uploaded.
- Core wallpaper playback requires no Accessibility, Screen Recording, microphone, camera, or administrator permission.
- Audio is not rendered and Now Playing controls are not registered.
- The optional screen-saver companion is copied only to `~/Library/Screen Savers` after explicit user action and can be removed from the app.
- The separate native Aerial experiment is opt-in, per-user, and exact-version-gated. It modifies only the disclosed wallpaper-library paths, uses ownership hashes and persistent backups, and refuses ambiguous restore operations.
- Motionpaper does not disable SIP, inject into `loginwindow`, install privileged daemons, or alter authentication components.
- FileVault unlock, cold boot, and logged-out login are outside the app's execution boundary.

The repository is distributed through GitHub rather than the Mac App Store. Code signing and notarization status can differ by release; verify the release notes and obtain builds only from this repository. Never disable system-wide Gatekeeper or SIP to run Motionpaper.

## Issues that are usually not vulnerabilities

The following are generally support or reliability bugs unless they cross a trust boundary:

- High CPU/GPU use from unusually demanding media
- A codec macOS cannot decode
- The screen saver being replaced by a static image at a protected login surface
- A local file becoming unavailable after it is moved or its volume disconnects
- Behavior in a locally modified or unsigned fork

When uncertain, report privately. The maintainer can reclassify the report without exposing it.
