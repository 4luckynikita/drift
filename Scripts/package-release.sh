#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPOSITORY_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

if [[ "${MOTIONPAPER_OUTPUT_LOCK_HELD:-0}" != "1" ]]; then
    exec "${SCRIPT_DIR}/with-output-lock.sh" "${SCRIPT_DIR}/package-release.sh" "$@"
fi

if [[ -n "${DEVELOPER_DIR:-}" ]]; then
    DEVELOPER_DIRECTORY="${DEVELOPER_DIR}"
elif [[ -x /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift ]]; then
    DEVELOPER_DIRECTORY="/Applications/Xcode.app/Contents/Developer"
else
    DEVELOPER_DIRECTORY="$(/usr/bin/xcode-select -p)"
fi
if [[ ! -x "${DEVELOPER_DIRECTORY}/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift" ]]; then
    printf 'error: a full Xcode toolchain was not found at %s\n' "${DEVELOPER_DIRECTORY}" >&2
    exit 69
fi
export DEVELOPER_DIR="${DEVELOPER_DIRECTORY}"

SOURCE_INFO_PLIST="${REPOSITORY_ROOT}/Resources/Info.plist"
PLIST_BUDDY="/usr/libexec/PlistBuddy"
VERSION="${1:-${MOTIONPAPER_VERSION:-$(${PLIST_BUDDY} -c 'Print :CFBundleShortVersionString' "${SOURCE_INFO_PLIST}")}}"
if [[ ! "${VERSION}" =~ ^[0-9]+([.][0-9]+){0,2}$ ]]; then
    printf 'error: release version must contain one to three numeric components (received %s)\n' "${VERSION}" >&2
    exit 64
fi

export MOTIONPAPER_VERSION="${VERSION}"
BUILD_ROOT="${MOTIONPAPER_BUILD_ROOT:-${REPOSITORY_ROOT}/build}"

if [[ "${MOTIONPAPER_SKIP_BUILD:-0}" != "1" ]]; then
    "${SCRIPT_DIR}/build-app.sh"
fi

APP_PATH="${BUILD_ROOT}/Release/Motionpaper.app"
"${SCRIPT_DIR}/verify.sh" "${APP_PATH}"

ARTIFACT_DIRECTORY="${BUILD_ROOT}/Artifacts"
ARCHIVE_NAME="Motionpaper-${VERSION}-macOS-universal.zip"
ARCHIVE_PATH="${ARTIFACT_DIRECTORY}/${ARCHIVE_NAME}"
CHECKSUM_PATH="${ARCHIVE_PATH}.sha256"
/bin/mkdir -p "${ARTIFACT_DIRECTORY}"
/bin/rm -f -- "${ARCHIVE_PATH}" "${CHECKSUM_PATH}"

create_archive() {
    /bin/rm -f -- "${ARCHIVE_PATH}" "${CHECKSUM_PATH}"
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "${APP_PATH}" "${ARCHIVE_PATH}"
    (
        cd -- "${ARTIFACT_DIRECTORY}"
        /usr/bin/shasum -a 256 "${ARCHIVE_NAME}" > "${ARCHIVE_NAME}.sha256"
    )
}

create_archive

if [[ -n "${MOTIONPAPER_NOTARY_PROFILE:-}" ]]; then
    if [[ "${MOTIONPAPER_CODESIGN_IDENTITY:--}" == "-" ]]; then
        printf 'error: notarization requires a Developer ID signing identity\n' >&2
        exit 64
    fi

    printf 'Submitting archive to Apple notarization…\n'
    /usr/bin/xcrun notarytool submit \
        "${ARCHIVE_PATH}" \
        --keychain-profile "${MOTIONPAPER_NOTARY_PROFILE}" \
        --wait
    /usr/bin/xcrun stapler staple "${APP_PATH}"
    MOTIONPAPER_SKIP_TESTS=1 MOTIONPAPER_REQUIRE_GATEKEEPER=1 \
        "${SCRIPT_DIR}/verify.sh" "${APP_PATH}"
    create_archive
fi

printf 'Release archive: %s\n' "${ARCHIVE_PATH}"
printf 'SHA-256:        %s\n' "${CHECKSUM_PATH}"
