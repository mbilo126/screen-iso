#!/usr/bin/env bash
# Builds build/ScreenISO.app: release binary, Info.plist, the icon, the two screen savers from Saver/build.sh with
# their preview videos, the Claude Code skill, ad-hoc signature.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${ROOT}/build/ScreenISO.app"
CONTENTS="${APP}/Contents"
SAVER_NAMES=(ScreenISOSaver.saver ScreenISOClawd.saver)
SAVER_BUILD_DIR="${ROOT}/Saver/build"
ICON_SOURCE="${ROOT}/Resources/AppIcon.icns"
PREVIEW_DIR="${ROOT}/Resources/Previews"
SKILL_DIR="${ROOT}/Resources/ClaudeSkill"
SKILL_NAME="screeniso-salvaschermo"

fail() {
    echo "error: $*" >&2
    exit 1
}

step() {
    echo "==> $*"
}

cd "${ROOT}"

step "swift build -c release"
swift build -c release --product ScreenISO
BIN_DIR="$(swift build -c release --show-bin-path)"
BINARY="${BIN_DIR}/ScreenISO"
[[ -x "${BINARY}" ]] || fail "release binary not found at ${BINARY}"

step "Saver/build.sh"
"${ROOT}/Saver/build.sh" || fail "Saver/build.sh failed"
for saver in "${SAVER_NAMES[@]}"; do
    [[ -d "${SAVER_BUILD_DIR}/${saver}" ]] || fail "screen saver bundle not found at ${SAVER_BUILD_DIR}/${saver}"
done

step "assemble ${APP}"
rm -rf "${APP}"
mkdir -p "${CONTENTS}/MacOS" "${CONTENTS}/Resources"
cp "${BINARY}" "${CONTENTS}/MacOS/ScreenISO"
cp "${ROOT}/Resources/Info.plist" "${CONTENTS}/Info.plist"
plutil -lint "${CONTENTS}/Info.plist" >/dev/null || fail "invalid Info.plist"
printf 'APPL????' > "${CONTENTS}/PkgInfo"
[[ -f "${ICON_SOURCE}" ]] || fail "icon not found at ${ICON_SOURCE}: run make icon"
cp "${ICON_SOURCE}" "${CONTENTS}/Resources/AppIcon.icns"
for saver in "${SAVER_NAMES[@]}"; do
    ditto "${SAVER_BUILD_DIR}/${saver}" "${CONTENTS}/Resources/${saver}"
    preview="${saver%.saver}.mp4"
    [[ -f "${PREVIEW_DIR}/${preview}" ]] || fail "${PREVIEW_DIR}/${preview} not found: run make previews"
    install -d "${CONTENTS}/Resources/Previews"
    install -m 644 "${PREVIEW_DIR}/${preview}" "${CONTENTS}/Resources/Previews/${preview}"
done

[[ -f "${SKILL_DIR}/${SKILL_NAME}/SKILL.md" ]] || fail "${SKILL_DIR}/${SKILL_NAME}/SKILL.md not found"
ditto "${SKILL_DIR}/${SKILL_NAME}" "${CONTENTS}/Resources/ClaudeSkill/${SKILL_NAME}"

step "codesign (ad-hoc): nested savers first, then the app"
for saver in "${SAVER_NAMES[@]}"; do
    codesign --force --sign - --timestamp=none "${CONTENTS}/Resources/${saver}"
done
codesign --force --sign - --timestamp=none --identifier it.yellowtech.screeniso "${APP}"
codesign --verify --deep --strict "${APP}" || fail "codesign verification failed"

echo "built ${APP}"
