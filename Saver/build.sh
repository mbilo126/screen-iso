#!/usr/bin/env bash
# Builds Saver/build/ScreenISOSaver.saver and Saver/build/ScreenISOClawd.saver with clang only (no Xcode) and
# signs them ad-hoc.
set -euo pipefail

SAVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${SAVER_DIR}/build"
MIN_MACOS="14.0"

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
CLANG="$(xcrun --find clang)"

COMMON_FLAGS=(
    -isysroot "${SDK_PATH}"
    -mmacosx-version-min="${MIN_MACOS}"
    -fobjc-arc
    -O2
    -Wall -Wextra -Werror
)

probe_arch() {
    local arch="$1"
    local probe_dir status=0
    probe_dir="$(mktemp -d)"
    printf '#import <ScreenSaver/ScreenSaver.h>\n@interface P : ScreenSaverView\n@end\n@implementation P\n@end\n' \
        > "${probe_dir}/probe.m"
    "${CLANG}" "${COMMON_FLAGS[@]}" -arch "${arch}" -bundle \
        -framework ScreenSaver -framework AppKit \
        -o "${probe_dir}/probe" "${probe_dir}/probe.m" >/dev/null 2>&1 || status=$?
    rm -rf "${probe_dir}"
    return "${status}"
}

ARCH_FLAGS=(-arch arm64)
ARCHS="arm64"
if probe_arch x86_64; then
    ARCH_FLAGS+=(-arch x86_64)
    ARCHS="arm64 x86_64"
else
    echo "warning: x86_64 not supported by this toolchain, building arm64 only" >&2
fi

# Usage: build_saver <executable name> <Info.plist> <sources...>
build_saver() {
    local name="$1" plist="$2"
    shift 2
    local bundle="${BUILD_DIR}/${name}.saver"
    rm -rf "${bundle}"
    mkdir -p "${bundle}/Contents/MacOS"

    "${CLANG}" "${COMMON_FLAGS[@]}" "${ARCH_FLAGS[@]}" \
        -bundle \
        -framework ScreenSaver -framework AppKit -framework QuartzCore -framework Foundation \
        -o "${bundle}/Contents/MacOS/${name}" \
        "$@"

    cp "${plist}" "${bundle}/Contents/Info.plist"
    plutil -lint "${bundle}/Contents/Info.plist" >/dev/null
    printf 'BNDL????' > "${bundle}/Contents/PkgInfo"

    codesign --force --sign - --timestamp=none "${bundle}"
    codesign --verify --strict "${bundle}"

    echo "built ${bundle} (${ARCHS})"
}

build_saver ScreenISOSaver "${SAVER_DIR}/Info.plist" \
    "${SAVER_DIR}/ScreenISOSaverView.m" \
    "${SAVER_DIR}/ScreenISOTruchetField.m"

build_saver ScreenISOClawd "${SAVER_DIR}/Clawd/Info.plist" \
    "${SAVER_DIR}/Clawd/ScreenISOClawdView.m" \
    "${SAVER_DIR}/Clawd/ScreenISOClawdSessions.m"
