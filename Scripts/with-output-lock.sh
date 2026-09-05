#!/usr/bin/env bash

set -euo pipefail

if (( $# == 0 )); then
    printf 'error: with-output-lock requires a command\n' >&2
    exit 64
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPOSITORY_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

# build-app, verify, and package-release all operate on build/Release. Keep
# those operations mutually exclusive so two developer shells cannot race the
# final rm/mv and accidentally nest one Motionpaper.app inside another. A
# package invocation holds the lock across build, verification, and archiving;
# nested scripts inherit the marker and execute directly.
if [[ "${MOTIONPAPER_OUTPUT_LOCK_HELD:-0}" == "1" ]]; then
    exec "$@"
fi

exec /usr/bin/lockf \
    -k \
    -t 600 \
    "${REPOSITORY_ROOT}/.motionpaper-output.lock" \
    /usr/bin/env MOTIONPAPER_OUTPUT_LOCK_HELD=1 "$@"
