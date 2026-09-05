#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPOSITORY_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

if [[ "${MOTIONPAPER_OUTPUT_LOCK_HELD:-0}" != "1" ]]; then
    exec "${SCRIPT_DIR}/with-output-lock.sh" "${SCRIPT_DIR}/build-app.sh" "$@"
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
    printf 'Set DEVELOPER_DIR to an Xcode Developer directory and try again.\n' >&2
    exit 69
fi
export DEVELOPER_DIR="${DEVELOPER_DIRECTORY}"

SWIFT="${DEVELOPER_DIRECTORY}/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift"
XCRUN="/usr/bin/xcrun"
PLIST_BUDDY="/usr/libexec/PlistBuddy"

CONFIGURATION="${MOTIONPAPER_CONFIGURATION:-release}"
MINIMUM_MACOS_VERSION="14.0"
BUILD_ROOT="${MOTIONPAPER_BUILD_ROOT:-${REPOSITORY_ROOT}/build}"
RELEASE_DIRECTORY="${BUILD_ROOT}/Release"
APP_PATH="${RELEASE_DIRECTORY}/Motionpaper.app"
SCRATCH_ROOT="${REPOSITORY_ROOT}/.build/motionpaper"
INFO_PLIST_SOURCE="${REPOSITORY_ROOT}/Resources/Info.plist"
LICENSE_SOURCE="${REPOSITORY_ROOT}/LICENSE"

missing_paths=()
for required_path in \
    "${REPOSITORY_ROOT}/Package.swift" \
    "${REPOSITORY_ROOT}/Sources/Motionpaper" \
    "${REPOSITORY_ROOT}/Sources/MotionpaperCore" \
    "${REPOSITORY_ROOT}/Tests/MotionpaperCoreTests" \
    "${INFO_PLIST_SOURCE}" \
    "${LICENSE_SOURCE}"; do
    if [[ ! -e "${required_path}" ]]; then
        missing_paths+=("${required_path}")
    fi
done

if (( ${#missing_paths[@]} > 0 )); then
    printf 'Motionpaper build inputs are not ready yet:\n' >&2
    for missing_path in "${missing_paths[@]}"; do
        printf '  - %s\n' "${missing_path}" >&2
    done
    exit 66
fi

VERSION="${MOTIONPAPER_VERSION:-$(${PLIST_BUDDY} -c 'Print :CFBundleShortVersionString' "${INFO_PLIST_SOURCE}")}"
if [[ ! "${VERSION}" =~ ^[0-9]+([.][0-9]+){0,2}$ ]]; then
    printf 'error: MOTIONPAPER_VERSION must contain one to three numeric components (received %s)\n' "${VERSION}" >&2
    exit 64
fi

if [[ -n "${MOTIONPAPER_BUILD_NUMBER:-}" ]]; then
    BUILD_NUMBER="${MOTIONPAPER_BUILD_NUMBER}"
elif /usr/bin/git -C "${REPOSITORY_ROOT}" rev-parse --verify HEAD >/dev/null 2>&1; then
    BUILD_NUMBER="$(/usr/bin/git -C "${REPOSITORY_ROOT}" rev-list --count HEAD)"
else
    BUILD_NUMBER="1"
fi

if [[ ! "${BUILD_NUMBER}" =~ ^[0-9]+([.][0-9]+){0,2}$ ]]; then
    printf 'error: MOTIONPAPER_BUILD_NUMBER must be numeric (received %s)\n' "${BUILD_NUMBER}" >&2
    exit 64
fi

IDENTITY="${MOTIONPAPER_CODESIGN_IDENTITY:--}"
if [[ "${IDENTITY}" == "-" ]]; then
    SIGNING_TIMESTAMP=(--timestamp=none)
else
    SIGNING_TIMESTAMP=(--timestamp)
fi

build_architecture() {
    local architecture="$1"
    local triple="${architecture}-apple-macosx${MINIMUM_MACOS_VERSION}"
    local scratch_path="${SCRATCH_ROOT}/${architecture}"

    printf 'Building Motionpaper for %s (macOS %s or newer)…\n' "${architecture}" "${MINIMUM_MACOS_VERSION}" >&2
    if ! "${SWIFT}" build \
        --package-path "${REPOSITORY_ROOT}" \
        --configuration "${CONFIGURATION}" \
        --triple "${triple}" \
        --scratch-path "${scratch_path}" \
        --product Motionpaper >&2; then
        printf 'error: Motionpaper failed to build for %s\n' "${architecture}" >&2
        return 1
    fi

    "${SWIFT}" build \
        --package-path "${REPOSITORY_ROOT}" \
        --configuration "${CONFIGURATION}" \
        --triple "${triple}" \
        --scratch-path "${scratch_path}" \
        --show-bin-path
}

/bin/mkdir -p "${RELEASE_DIRECTORY}" "${SCRATCH_ROOT}"

ARM64_OUTPUT="$(build_architecture arm64)"
ARM64_BINARY_DIRECTORY="${ARM64_OUTPUT##*$'\n'}"
X86_64_OUTPUT="$(build_architecture x86_64)"
X86_64_BINARY_DIRECTORY="${X86_64_OUTPUT##*$'\n'}"

ARM64_BINARY="${ARM64_BINARY_DIRECTORY}/Motionpaper"
X86_64_BINARY="${X86_64_BINARY_DIRECTORY}/Motionpaper"
for binary in "${ARM64_BINARY}" "${X86_64_BINARY}"; do
    if [[ ! -x "${binary}" ]]; then
        printf 'error: SwiftPM did not produce %s\n' "${binary}" >&2
        exit 70
    fi
done

STAGING_DIRECTORY="$(/usr/bin/mktemp -d "${BUILD_ROOT}/.motionpaper-app.XXXXXX")"
cleanup() {
    if [[ -n "${STAGING_DIRECTORY:-}" && -d "${STAGING_DIRECTORY}" ]]; then
        /bin/rm -rf -- "${STAGING_DIRECTORY}"
    fi
}
trap cleanup EXIT

STAGED_APP="${STAGING_DIRECTORY}/Motionpaper.app"
CONTENTS_DIRECTORY="${STAGED_APP}/Contents"
/bin/mkdir -p \
    "${CONTENTS_DIRECTORY}/MacOS" \
    "${CONTENTS_DIRECTORY}/Resources" \
    "${CONTENTS_DIRECTORY}/PlugIns"

"${XCRUN}" lipo -create \
    "${ARM64_BINARY}" \
    "${X86_64_BINARY}" \
    -output "${CONTENTS_DIRECTORY}/MacOS/Motionpaper"
/bin/chmod 0755 "${CONTENTS_DIRECTORY}/MacOS/Motionpaper"

/bin/cp "${INFO_PLIST_SOURCE}" "${CONTENTS_DIRECTORY}/Info.plist"
/bin/cp "${LICENSE_SOURCE}" "${CONTENTS_DIRECTORY}/Resources/LICENSE.txt"
"${PLIST_BUDDY}" -c "Set :CFBundleShortVersionString ${VERSION}" "${CONTENTS_DIRECTORY}/Info.plist"
"${PLIST_BUDDY}" -c "Set :CFBundleVersion ${BUILD_NUMBER}" "${CONTENTS_DIRECTORY}/Info.plist"
printf 'APPL????' > "${CONTENTS_DIRECTORY}/PkgInfo"

for resource in "${REPOSITORY_ROOT}/Resources/"*; do
    if [[ ! -e "${resource}" || "$(basename -- "${resource}")" == "Info.plist" ]]; then
        continue
    fi
    /usr/bin/ditto "${resource}" "${CONTENTS_DIRECTORY}/Resources/$(basename -- "${resource}")"
done

if [[ ! -f "${CONTENTS_DIRECTORY}/Resources/AppIcon.icns" ]]; then
    printf 'warning: Resources/AppIcon.icns is absent; the app will use the generic icon.\n' >&2
fi

SCREEN_SAVER_SOURCE="${REPOSITORY_ROOT}/ScreenSaver/Sources"
if [[ -d "${SCREEN_SAVER_SOURCE}" ]] && /usr/bin/find "${SCREEN_SAVER_SOURCE}" -type f \( -name '*.m' -o -name '*.mm' \) -print -quit | /usr/bin/grep -q .; then
    MOTIONPAPER_VERSION="${VERSION}" \
    MOTIONPAPER_BUILD_NUMBER="${BUILD_NUMBER}" \
    MOTIONPAPER_CODESIGN_IDENTITY="${IDENTITY}" \
        "${SCRIPT_DIR}/build-screensaver.sh" \
        "${CONTENTS_DIRECTORY}/PlugIns/Motionpaper.saver"
else
    printf 'warning: screen saver sources are not present yet; skipping the experimental companion.\n' >&2
fi

/usr/bin/codesign \
    --force \
    --options runtime \
    "${SIGNING_TIMESTAMP[@]}" \
    --sign "${IDENTITY}" \
    "${STAGED_APP}"

/bin/rm -rf -- "${APP_PATH}"
/bin/mv "${STAGED_APP}" "${APP_PATH}"

printf 'Built %s (%s, build %s).\n' "${APP_PATH}" "${VERSION}" "${BUILD_NUMBER}"
