#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${ROOT_DIR}"

APP_NAME="DeskShelf"
APP_BUNDLE="${APP_BUNDLE:-${ROOT_DIR}/${APP_NAME}.app}"
OUTPUT_DIR="${OUTPUT_DIR:-${ROOT_DIR}/dist}"
ARCH_SUFFIX="${ARCH_SUFFIX:-universal}"
APP_VERSION="${APP_VERSION:-}"

resolve_package_version() {
    if [[ -f "${ROOT_DIR}/package.json" ]]; then
        sed -nE 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "${ROOT_DIR}/package.json" | head -n 1
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --version)
            APP_VERSION="$2"
            shift 2
            ;;
        --arch)
            ARCH_SUFFIX="$2"
            shift 2
            ;;
        --app)
            APP_BUNDLE="$2"
            shift 2
            ;;
        --out-dir)
            OUTPUT_DIR="$2"
            shift 2
            ;;
        -h|--help)
            cat << 'USAGE'
Usage: ./scripts/create-dmg.sh [--version <ver>] [--arch <suffix>] [--app <path>] [--out-dir <dir>]

Packages DeskShelf.app into a distributable macOS disk image (.dmg) with an
Applications folder symlink for drag-and-drop installation.
USAGE
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
    esac
done

if [[ ! -d "${APP_BUNDLE}" ]]; then
    echo "Error: App bundle not found at ${APP_BUNDLE}" >&2
    echo "Run './build_app.sh' first." >&2
    exit 1
fi

if [[ -z "${APP_VERSION}" ]]; then
    APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "${APP_BUNDLE}/Contents/Info.plist" 2>/dev/null || true)"
fi
if [[ -z "${APP_VERSION}" ]]; then
    APP_VERSION="$(resolve_package_version)"
fi
if [[ -z "${APP_VERSION}" ]]; then
    APP_VERSION="0.1.0"
fi

mkdir -p "${OUTPUT_DIR}"
DMG_NAME="${APP_NAME}_${APP_VERSION}_${ARCH_SUFFIX}.dmg"
DMG_PATH="${OUTPUT_DIR}/${DMG_NAME}"

STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/deskshelf-dmg.XXXXXX")"
cleanup() {
    rm -rf "${STAGING_DIR}"
}
trap cleanup EXIT

echo "==> Preparing DMG staging directory..."
cp -R "${APP_BUNDLE}" "${STAGING_DIR}/${APP_NAME}.app"
ln -s /Applications "${STAGING_DIR}/Applications"

rm -f "${DMG_PATH}"
echo "==> Creating ${DMG_NAME}..."
hdiutil create \
    -volname "${APP_NAME} ${APP_VERSION}" \
    -srcfolder "${STAGING_DIR}" \
    -ov \
    -format UDZO \
    "${DMG_PATH}"

echo "==> Created DMG: ${DMG_PATH}"
shasum -a 256 "${DMG_PATH}"
