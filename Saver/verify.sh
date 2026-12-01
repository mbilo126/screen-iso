#!/usr/bin/env bash
# Builds both savers, runs their offscreen harnesses (PNGs in Saver/build/renders and Saver/build/renders-clawd)
# and renders Saver/build/preview.mp4 and Saver/build/preview-clawd.mp4 (skip with --no-video, it takes minutes).
# With --soak it also measures CPU in an on-screen window for 30 s per saver.
# Never installs a saver and never starts ScreenSaverEngine.
set -euo pipefail

SAVER_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD_DIR="${SAVER_DIR}/build"
BUNDLE="${BUILD_DIR}/ScreenISOSaver.saver"
CLAWD_BUNDLE="${BUILD_DIR}/ScreenISOClawd.saver"
HARNESS="${BUILD_DIR}/saver-harness"
CLAWD_HARNESS="${BUILD_DIR}/clawd-harness"
RENDER_DIR="${BUILD_DIR}/renders"
CLAWD_RENDER_DIR="${BUILD_DIR}/renders-clawd"
VIDEO="${BUILD_DIR}/preview.mp4"
CLAWD_VIDEO="${BUILD_DIR}/preview-clawd.mp4"
SOAK=0
VIDEO_ENABLED=1
for arg in "$@"; do
    case "${arg}" in
        --soak) SOAK=1 ;;
        --no-video) VIDEO_ENABLED=0 ;;
        *) echo "unknown option: ${arg}" >&2; exit 2 ;;
    esac
done

"${SAVER_DIR}/build.sh"

SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
CLANG="$(xcrun --find clang)"

compile_harness() {
    local output="$1" source="$2"
    "${CLANG}" \
        -isysroot "${SDK_PATH}" -mmacosx-version-min=14.0 \
        -fobjc-arc -O1 -Wall -Wextra -Werror -Wno-arc-performSelector-leaks \
        -framework AppKit -framework QuartzCore \
        -o "${output}" "${source}" "${SAVER_DIR}/Harness/Support.m"
}

compile_harness "${HARNESS}" "${SAVER_DIR}/Harness/main.m"
compile_harness "${CLAWD_HARNESS}" "${SAVER_DIR}/Harness/clawd.m"

rm -rf "${RENDER_DIR}" "${CLAWD_RENDER_DIR}"
mkdir -p "${RENDER_DIR}" "${CLAWD_RENDER_DIR}"
"${HARNESS}" check "${BUNDLE}" "${RENDER_DIR}"
"${CLAWD_HARNESS}" check "${CLAWD_BUNDLE}" "${BUNDLE}" "${CLAWD_RENDER_DIR}"

FFMPEG="$(command -v ffmpeg || true)"
[[ -z "${FFMPEG}" && -x /opt/homebrew/bin/ffmpeg ]] && FFMPEG=/opt/homebrew/bin/ffmpeg

# Usage: render_video <harness> <bundle> <output> <seconds> <fps>
render_video() {
    local harness="$1" bundle="$2" output="$3" seconds="$4" fps="$5"
    rm -f "${output}"
    "${harness}" video "${bundle}" "${seconds}" "${fps}" \
        | "${FFMPEG}" -v error -y -f rawvideo -pix_fmt rgba -s 1512x982 -r "${fps}" -i - \
            -c:v libx264 -pix_fmt yuv420p -crf 18 -preset medium -movflags +faststart "${output}"
    echo "preview video: ${output}"
}

if [[ "${VIDEO_ENABLED}" == 0 ]]; then
    echo "preview videos skipped (--no-video)"
elif [[ -n "${FFMPEG}" ]]; then
    render_video "${HARNESS}" "${BUNDLE}" "${VIDEO}" 15 30
    render_video "${CLAWD_HARNESS}" "${CLAWD_BUNDLE}" "${CLAWD_VIDEO}" 16 60
else
    echo "warning: ffmpeg not found, skipping ${VIDEO} and ${CLAWD_VIDEO}" >&2
fi

if [[ "${SOAK}" == 1 ]]; then
    "${HARNESS}" soak "${BUNDLE}" 30
    "${CLAWD_HARNESS}" soak "${CLAWD_BUNDLE}" 30
fi

for saver in ScreenISOSaver ScreenISOClawd; do
    executable="${BUILD_DIR}/${saver}.saver/Contents/MacOS/${saver}"
    file "${executable}"
    lipo -archs "${executable}"
    codesign --verify --strict --verbose=2 "${BUILD_DIR}/${saver}.saver"
done
