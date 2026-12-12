#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPOSITORY_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

if [[ -n "${DEVELOPER_DIR:-}" ]]; then
    DEVELOPER_DIRECTORY="${DEVELOPER_DIR}"
elif [[ -x /Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang ]]; then
    DEVELOPER_DIRECTORY="/Applications/Xcode.app/Contents/Developer"
else
    DEVELOPER_DIRECTORY="$(/usr/bin/xcode-select -p)"
fi
if [[ ! -x "${DEVELOPER_DIRECTORY}/Toolchains/XcodeDefault.xctoolchain/usr/bin/clang" ]]; then
    printf 'error: a full Xcode toolchain was not found at %s\n' "${DEVELOPER_DIRECTORY}" >&2
    exit 69
fi
export DEVELOPER_DIR="${DEVELOPER_DIRECTORY}"

XCRUN="/usr/bin/xcrun"
PLIST_BUDDY="/usr/libexec/PlistBuddy"
SOURCE_DIRECTORY="${MOTIONPAPER_SCREENSAVER_SOURCE_DIR:-${REPOSITORY_ROOT}/ScreenSaver/Sources}"
RESOURCE_DIRECTORY="${MOTIONPAPER_SCREENSAVER_RESOURCE_DIR:-${REPOSITORY_ROOT}/ScreenSaver/Resources}"
INFO_PLIST_SOURCE="${MOTIONPAPER_SCREENSAVER_INFO_PLIST:-${REPOSITORY_ROOT}/ScreenSaver/Info.plist}"
OWNERSHIP_PLIST_SOURCE="${RESOURCE_DIRECTORY}/MotionpaperOwnership.plist"
OUTPUT_PATH="${1:-${MOTIONPAPER_SCREENSAVER_OUTPUT_PATH:-${REPOSITORY_ROOT}/build/Release/Motionpaper.saver}}"
MINIMUM_MACOS_VERSION="14.0"
EXECUTABLE_NAME="MotionpaperScreenSaver"
IDENTITY="${MOTIONPAPER_CODESIGN_IDENTITY:--}"

if [[ ! -f "${INFO_PLIST_SOURCE}" ]]; then
    printf 'error: screen saver Info.plist is not ready at %s\n' "${INFO_PLIST_SOURCE}" >&2
    exit 66
fi
if [[ ! -f "${OWNERSHIP_PLIST_SOURCE}" ]]; then
    printf 'error: screen saver ownership marker is missing at %s\n' "${OWNERSHIP_PLIST_SOURCE}" >&2
    exit 66
fi
/usr/bin/plutil -lint "${OWNERSHIP_PLIST_SOURCE}" >/dev/null

sources=()
if [[ -d "${SOURCE_DIRECTORY}" ]]; then
    while IFS= read -r -d '' source_file; do
        sources+=("${source_file}")
    done < <(/usr/bin/find "${SOURCE_DIRECTORY}" -type f \( -name '*.m' -o -name '*.mm' \) -print0)
fi

if (( ${#sources[@]} == 0 )); then
    printf 'error: no Objective-C screen saver sources are ready in %s\n' "${SOURCE_DIRECTORY}" >&2
    exit 66
fi

VERSION="${MOTIONPAPER_VERSION:-1.1.0}"
BUILD_NUMBER="${MOTIONPAPER_BUILD_NUMBER:-1}"
if [[ ! "${VERSION}" =~ ^[0-9]+([.][0-9]+){0,2}$ ]]; then
    printf 'error: invalid Motionpaper version %s\n' "${VERSION}" >&2
    exit 64
fi
if [[ ! "${BUILD_NUMBER}" =~ ^[0-9]+([.][0-9]+){0,2}$ ]]; then
    printf 'error: invalid Motionpaper build number %s\n' "${BUILD_NUMBER}" >&2
    exit 64
fi

OUTPUT_PARENT="$(dirname -- "${OUTPUT_PATH}")"
/bin/mkdir -p "${OUTPUT_PARENT}"
STAGING_DIRECTORY="$(/usr/bin/mktemp -d "${OUTPUT_PARENT}/.motionpaper-saver.XXXXXX")"
cleanup() {
    if [[ -n "${STAGING_DIRECTORY:-}" && -d "${STAGING_DIRECTORY}" ]]; then
        /bin/rm -rf -- "${STAGING_DIRECTORY}"
    fi
}
trap cleanup EXIT

STAGED_BUNDLE="${STAGING_DIRECTORY}/Motionpaper.saver"
CONTENTS_DIRECTORY="${STAGED_BUNDLE}/Contents"
/bin/mkdir -p "${CONTENTS_DIRECTORY}/MacOS" "${CONTENTS_DIRECTORY}/Resources"

SDK_PATH="$("${XCRUN}" --sdk macosx --show-sdk-path)"
CLANG="$("${XCRUN}" --find clang)"

"${CLANG}" \
    -arch arm64 \
    -arch x86_64 \
    -isysroot "${SDK_PATH}" \
    -mmacosx-version-min="${MINIMUM_MACOS_VERSION}" \
    -O2 \
    -DNDEBUG=1 \
    -fobjc-arc \
    -fmodules \
    -Wall \
    -Wextra \
    -I "${SOURCE_DIRECTORY}" \
    -bundle \
    "${sources[@]}" \
    -framework AppKit \
    -framework AVFoundation \
    -framework CoreGraphics \
    -framework CoreImage \
    -framework CoreMedia \
    -framework CoreVideo \
    -framework Foundation \
    -framework Metal \
    -framework MetalKit \
    -framework QuartzCore \
    -framework ScreenSaver \
    -o "${CONTENTS_DIRECTORY}/MacOS/${EXECUTABLE_NAME}"

/bin/chmod 0755 "${CONTENTS_DIRECTORY}/MacOS/${EXECUTABLE_NAME}"
/bin/cp "${INFO_PLIST_SOURCE}" "${CONTENTS_DIRECTORY}/Info.plist"
"${PLIST_BUDDY}" -c "Set :CFBundleExecutable ${EXECUTABLE_NAME}" "${CONTENTS_DIRECTORY}/Info.plist"
"${PLIST_BUDDY}" -c "Set :CFBundleShortVersionString ${VERSION}" "${CONTENTS_DIRECTORY}/Info.plist"
"${PLIST_BUDDY}" -c "Set :CFBundleVersion ${BUILD_NUMBER}" "${CONTENTS_DIRECTORY}/Info.plist"
printf 'BNDL????' > "${CONTENTS_DIRECTORY}/PkgInfo"

if [[ -d "${RESOURCE_DIRECTORY}" ]]; then
    for resource in "${RESOURCE_DIRECTORY}/"*; do
        if [[ ! -e "${resource}" ]]; then
            continue
        fi
        /usr/bin/ditto "${resource}" "${CONTENTS_DIRECTORY}/Resources/$(basename -- "${resource}")"
    done
fi

if [[ "${IDENTITY}" == "-" ]]; then
    SIGNING_TIMESTAMP=(--timestamp=none)
else
    SIGNING_TIMESTAMP=(--timestamp)
fi

/usr/bin/codesign \
    --force \
    --options runtime \
    "${SIGNING_TIMESTAMP[@]}" \
    --sign "${IDENTITY}" \
    "${STAGED_BUNDLE}"

for arch in arm64 x86_64; do "${XCRUN}" lipo "${CONTENTS_DIRECTORY}/MacOS/${EXECUTABLE_NAME}" -verify_arch "${arch}"; done
if ! /usr/bin/file "${CONTENTS_DIRECTORY}/MacOS/${EXECUTABLE_NAME}" | /usr/bin/grep -q 'bundle'; then
    printf 'error: screen saver executable is not an MH_BUNDLE\n' >&2
    exit 70
fi
/usr/bin/codesign --verify --strict --verbose=2 "${STAGED_BUNDLE}"

/bin/rm -rf -- "${OUTPUT_PATH}"
/bin/mv "${STAGED_BUNDLE}" "${OUTPUT_PATH}"

printf 'Built experimental screen saver at %s\n' "${OUTPUT_PATH}"
