# Security

Please report vulnerabilities privately through [GitHub's advisory form](https://github.com/4luckynikita/motionpaper/security/advisories/new), not in a public issue. Include the Motionpaper version, macOS version, and steps to reproduce. Leave out personal videos and unredacted diagnostics.

This is a personal project, so responses are best effort. Only the latest release is supported.

Motionpaper plays local media without uploading it, and wallpaper playback needs no special permissions. It never requests administrator access, disables SIP, or touches authentication components. The optional Lock Screen integrations are per-user: they install files under the current user's Library, prepare media in the user's temporary folder, and can be removed from the app.
