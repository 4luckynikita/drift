#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPOSITORY_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

if [[ "${MOTIONPAPER_OUTPUT_LOCK_HELD:-0}" != "1" ]]; then
    exec "${SCRIPT_DIR}/with-output-lock.sh" "${SCRIPT_DIR}/verify.sh" "$@"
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

BUILD_ROOT="${MOTIONPAPER_BUILD_ROOT:-${REPOSITORY_ROOT}/build}"
APP_PATH="${1:-${MOTIONPAPER_APP_PATH:-${BUILD_ROOT}/Release/Motionpaper.app}}"
APP_EXECUTABLE="${APP_PATH}/Contents/MacOS/Motionpaper"
APP_INFO_PLIST="${APP_PATH}/Contents/Info.plist"
APP_ICON="${APP_PATH}/Contents/Resources/AppIcon.icns"
APP_LICENSE="${APP_PATH}/Contents/Resources/LICENSE.txt"
SOURCE_INFO_PLIST="${REPOSITORY_ROOT}/Resources/Info.plist"
SCREEN_SAVER_PATH="${APP_PATH}/Contents/PlugIns/Motionpaper.saver"
SCREEN_SAVER_EXECUTABLE="${SCREEN_SAVER_PATH}/Contents/MacOS/MotionpaperScreenSaver"
SCREEN_SAVER_INFO_PLIST="${SCREEN_SAVER_PATH}/Contents/Info.plist"
SCREEN_SAVER_OWNERSHIP_PLIST="${SCREEN_SAVER_PATH}/Contents/Resources/MotionpaperOwnership.plist"
PLIST_BUDDY="/usr/libexec/PlistBuddy"

for required_path in "${APP_PATH}" "${APP_EXECUTABLE}" "${APP_INFO_PLIST}" "${APP_ICON}" "${APP_LICENSE}"; do
    if [[ ! -e "${required_path}" ]]; then
        printf 'error: expected build output is missing: %s\n' "${required_path}" >&2
        exit 66
    fi
done

printf 'Verifying app bundle structure…\n'
/usr/bin/plutil -lint "${APP_INFO_PLIST}"
[[ "$("${PLIST_BUDDY}" -c 'Print :CFBundleExecutable' "${APP_INFO_PLIST}")" == "Motionpaper" ]]
EXPECTED_BUNDLE_IDENTIFIER="$("${PLIST_BUDDY}" -c 'Print :CFBundleIdentifier' "${SOURCE_INFO_PLIST}")"
[[ "$("${PLIST_BUDDY}" -c 'Print :CFBundleIdentifier' "${APP_INFO_PLIST}")" == "${EXPECTED_BUNDLE_IDENTIFIER}" ]]
[[ "$("${PLIST_BUDDY}" -c 'Print :LSMinimumSystemVersion' "${APP_INFO_PLIST}")" == "14.0" ]]
[[ "$("${PLIST_BUDDY}" -c 'Print :LSUIElement' "${APP_INFO_PLIST}")" == "true" ]]

printf 'Verifying universal executables…\n'
for arch in arm64 x86_64; do /usr/bin/xcrun lipo "${APP_EXECUTABLE}" -verify_arch "${arch}"; done
if /usr/bin/otool -L "${APP_EXECUTABLE}" | /usr/bin/grep -Eq '/opt/homebrew|/usr/local'; then
    printf 'error: app executable contains a non-system Homebrew/local dynamic-library dependency\n' >&2
    /usr/bin/otool -L "${APP_EXECUTABLE}" >&2
    exit 70
fi

if [[ -d "${SCREEN_SAVER_PATH}" ]]; then
    for required_path in "${SCREEN_SAVER_EXECUTABLE}" "${SCREEN_SAVER_INFO_PLIST}" "${SCREEN_SAVER_OWNERSHIP_PLIST}"; do
        if [[ ! -e "${required_path}" ]]; then
            printf 'error: screen saver bundle input is missing: %s\n' "${required_path}" >&2
            exit 66
        fi
    done
    /usr/bin/plutil -lint "${SCREEN_SAVER_INFO_PLIST}" "${SCREEN_SAVER_OWNERSHIP_PLIST}"
    [[ "$("${PLIST_BUDDY}" -c 'Print :CFBundleIdentifier' "${SCREEN_SAVER_INFO_PLIST}")" == "io.github.fourluckynikita.motionpaper.screensaver" ]]
    [[ "$("${PLIST_BUDDY}" -c 'Print :CFBundleExecutable' "${SCREEN_SAVER_INFO_PLIST}")" == "MotionpaperScreenSaver" ]]
    [[ "$("${PLIST_BUDDY}" -c 'Print :NSPrincipalClass' "${SCREEN_SAVER_INFO_PLIST}")" == "MotionpaperScreenSaverView" ]]
    [[ "$("${PLIST_BUDDY}" -c 'Print :OwnerIdentifier' "${SCREEN_SAVER_OWNERSHIP_PLIST}")" == "io.github.fourluckynikita.motionpaper" ]]
    [[ "$("${PLIST_BUDDY}" -c 'Print :FormatVersion' "${SCREEN_SAVER_OWNERSHIP_PLIST}")" == "1" ]]
    for arch in arm64 x86_64; do /usr/bin/xcrun lipo "${SCREEN_SAVER_EXECUTABLE}" -verify_arch "${arch}"; done
    if ! /usr/bin/file "${SCREEN_SAVER_EXECUTABLE}" | /usr/bin/grep -q 'bundle'; then
        printf 'error: screen saver executable is not an MH_BUNDLE\n' >&2
        exit 70
    fi
else
    printf 'warning: experimental screen saver companion is not embedded.\n' >&2
    if [[ "${MOTIONPAPER_REQUIRE_SCREENSAVER:-1}" == "1" ]]; then
        exit 66
    fi
fi

printf 'Verifying code signatures…\n'
/usr/bin/codesign --verify --deep --strict --verbose=2 "${APP_PATH}"

if [[ "${MOTIONPAPER_SKIP_TESTS:-0}" != "1" ]]; then
    printf 'Running MotionpaperCore tests…\n'
    "${DEVELOPER_DIRECTORY}/Toolchains/XcodeDefault.xctoolchain/usr/bin/swift" test \
        --package-path "${REPOSITORY_ROOT}" \
        --scratch-path "${REPOSITORY_ROOT}/.build/tests" \
        --parallel
fi

if [[ "${MOTIONPAPER_RUN_SELF_TEST:-0}" == "1" ]]; then
    printf 'Running executable self-test…\n'
    "${APP_EXECUTABLE}" --self-test
fi

if /usr/sbin/spctl --assess --type execute "${APP_PATH}" >/dev/null 2>&1; then
    printf 'Gatekeeper assessment passed.\n'
elif [[ "${MOTIONPAPER_REQUIRE_GATEKEEPER:-0}" == "1" ]]; then
    printf 'error: Gatekeeper rejected the app bundle\n' >&2
    /usr/sbin/spctl --assess --type execute --verbose=2 "${APP_PATH}" >&2 || true
    exit 70
else
    printf 'Gatekeeper assessment did not pass (expected for an ad-hoc signed local build).\n'
fi

printf 'Motionpaper verification passed: %s\n' "${APP_PATH}"
