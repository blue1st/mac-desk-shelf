#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "${SCRIPT_DIR}"

APP_NAME="DeskShelf"
BUNDLE_DIR="${APP_NAME}.app"
KEEP_BUILD_CACHE="${KEEP_BUILD_CACHE:-0}"

for arg in "$@"; do
    case "${arg}" in
        --keep-cache)
            KEEP_BUILD_CACHE=1
            ;;
        -h|--help)
            cat << 'USAGE'
Usage: ./build_app.sh [--keep-cache]

Builds DeskShelf.app using SwiftPM.
By default, intermediate build files, module caches, and SwiftPM caches are
written to a temporary directory and automatically deleted when the build exits.

Options:
  --keep-cache   Keep incremental build cache in ./.build (or set KEEP_BUILD_CACHE=1)
  -h, --help     Show this help message
USAGE
            exit 0
            ;;
        *)
            echo "Unknown option: ${arg}" >&2
            echo "Run './build_app.sh --help' for usage." >&2
            exit 1
            ;;
    esac
done

SWIFT_BUILD_ARGS=(-c release --disable-index-store)
SHOW_BIN_ARGS=(-c release)
SCRATCH_DIR=""

cleanup() {
    if [[ -n "${SCRATCH_DIR}" && -d "${SCRATCH_DIR}" ]]; then
        rm -rf "${SCRATCH_DIR}"
    fi
}
trap cleanup EXIT

if [[ "${KEEP_BUILD_CACHE}" != "1" ]]; then
    BASE_TMP="${TMPDIR:-/tmp}"
    SCRATCH_DIR="$(mktemp -d "${BASE_TMP%/}/deskshelf-build.XXXXXX")"
    export CLANG_MODULE_CACHE_PATH="${SCRATCH_DIR}/module-cache"
    SWIFT_BUILD_ARGS+=(
        --scratch-path "${SCRATCH_DIR}/build"
        --cache-path "${SCRATCH_DIR}/spm-cache"
    )
    SHOW_BIN_ARGS+=(
        --scratch-path "${SCRATCH_DIR}/build"
        --cache-path "${SCRATCH_DIR}/spm-cache"
    )
    echo "==> Building ${APP_NAME} (release, ephemeral build cache)..."
else
    echo "==> Building ${APP_NAME} (release, keeping ./.build cache)..."
fi

swift build "${SWIFT_BUILD_ARGS[@]}"

BIN_PATH="$(swift build "${SHOW_BIN_ARGS[@]}" --show-bin-path)/${APP_NAME}"

echo "==> Creating ${BUNDLE_DIR} bundle..."
rm -rf "${BUNDLE_DIR}"
mkdir -p "${BUNDLE_DIR}/Contents/MacOS"
mkdir -p "${BUNDLE_DIR}/Contents/Resources"

cp "${BIN_PATH}" "${BUNDLE_DIR}/Contents/MacOS/${APP_NAME}"
chmod +x "${BUNDLE_DIR}/Contents/MacOS/${APP_NAME}"

cat << 'PLIST' > "${BUNDLE_DIR}/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ja</string>
    <key>CFBundleExecutable</key>
    <string>DeskShelf</string>
    <key>CFBundleIdentifier</key>
    <string>com.deskshelf.desktop</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DeskShelf</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "${BUNDLE_DIR}" 2>/dev/null || true

echo "==> Done! Built at: ${SCRIPT_DIR}/${BUNDLE_DIR}"
if [[ "${KEEP_BUILD_CACHE}" != "1" && -d "${SCRIPT_DIR}/.build" ]]; then
    echo "==> Note: Existing ./.build cache detected. Run 'bash clean.sh' to remove it."
fi
