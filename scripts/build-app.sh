#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="ZeroType"
APP_BUNDLE="${ROOT_DIR}/dist/${APP_NAME}.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"
RESOURCES_DIR="${CONTENTS_DIR}/Resources"

cd "${ROOT_DIR}"

echo "==> Building ${APP_NAME} (release)..."
swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
EXECUTABLE="${BIN_DIR}/${APP_NAME}"

if [[ ! -f "${EXECUTABLE}" ]]; then
  echo "Error: executable not found at ${EXECUTABLE}" >&2
  exit 1
fi

echo "==> Packaging ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RESOURCES_DIR}"
cp "${EXECUTABLE}" "${MACOS_DIR}/${APP_NAME}"
chmod +x "${MACOS_DIR}/${APP_NAME}"
cp "${ROOT_DIR}/Resources/Info.plist" "${CONTENTS_DIR}/Info.plist"

echo "==> Ad-hoc code signing..."
codesign --force --deep --sign - "${APP_BUNDLE}"

echo "==> Verifying signature and Info.plist..."
codesign --verify --deep --strict "${APP_BUNDLE}"
plutil -lint "${CONTENTS_DIR}/Info.plist"

echo ""
echo "Build complete: ${APP_BUNDLE}"
echo "Launch with:    open \"${APP_BUNDLE}\""
echo "Optional install: cp -R \"${APP_BUNDLE}\" /Applications/"
