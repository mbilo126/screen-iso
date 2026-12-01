#!/usr/bin/env bash
# Renders the videos of the screen saver previews in the panel into Resources/Previews, one per saver. They are committed, so
# a normal build does not run this: run `make previews` again only when a saver changes. Takes minutes, needs ffmpeg.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="${ROOT}/Saver/build"
TARGET_DIR="${ROOT}/Resources/Previews"
WIDTH=756
COLOR_TAGS="setparams=colorspace=bt709:color_primaries=bt709:color_trc=iec61966-2-1"

FFMPEG="$(command -v ffmpeg || true)"
[[ -n "${FFMPEG}" ]] || { echo "error: ffmpeg not found" >&2; exit 1; }

# Checks the savers and renders the full size videos this script scales down.
"${ROOT}/Saver/verify.sh"

mkdir -p "${TARGET_DIR}"

# Usage: scale <full size video> <saver name>
scale() {
    local source="$1" target="${TARGET_DIR}/$2.mp4"
    # The source comes from sRGB pixels through ffmpeg's default BT.601 matrix, untagged: without the conversion and
    # the tags macOS shows shifted colours.
    "${FFMPEG}" -v error -y -i "${source}" -an \
        -vf "scale=${WIDTH}:-2:flags=lanczos:in_color_matrix=bt601:out_color_matrix=bt709,${COLOR_TAGS}" \
        -c:v libx264 -profile:v high -pix_fmt yuv420p -crf 26 -preset slow -movflags +faststart \
        -map_metadata -1 "${target}"
    echo "built ${target} ($(stat -f %z "${target}") bytes)"
}

scale "${SOURCE_DIR}/preview.mp4" ScreenISOSaver
scale "${SOURCE_DIR}/preview-clawd.mp4" ScreenISOClawd
