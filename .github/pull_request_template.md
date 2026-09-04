## Summary

<!-- What user-visible or engineering problem does this solve? Keep this concrete. -->

Closes #

## Approach

<!-- Describe the important design decisions, especially changes to playback, display identity, persistence, permissions, or system integration. -->

## Verification

<!-- List automated commands and manual configurations tested. Include Mac model/chip, macOS version, displays, media characteristics, and power state when relevant. -->

```text
make lint
make test
make verify
```

## Evidence

<!-- Add redacted screenshots, recordings, logs, or before/after measurements when they make the change easier to review. Never attach private wallpaper media or identifying local paths. -->

## Checklist

- [ ] The change is focused and contains no unrelated formatting or refactoring.
- [ ] `make test` passes locally, or I explained why a test cannot run.
- [ ] I added or updated tests for observable behavior.
- [ ] I manually verified affected desktop/window behavior where automation is insufficient.
- [ ] I considered multiple displays, Spaces, sleep/wake, and missing media where relevant.
- [ ] I checked keyboard use, VoiceOver labels, contrast, and Reduce Motion where relevant.
- [ ] I measured or reasoned about decode, render, memory, and battery impact.
- [ ] The change adds no unmentioned analytics, network access, permissions, audio output, or Now Playing state.
- [ ] User-facing changes are documented in README/docs and `CHANGELOG.md`.
- [ ] New media or artwork is synthetic, original, or accompanied by compatible license information.
- [ ] Lock Screen changes remain per-user, reversible, unprivileged, and explicitly labeled experimental.
