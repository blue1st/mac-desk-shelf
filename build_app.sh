#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "${SCRIPT_DIR}"

APP_NAME="DeskShelf"
BUNDLE_DIR="${APP_NAME}.app"
KEEP_BUILD_CACHE="${KEEP_BUILD_CACHE:-0}"
UNIVERSAL="${UNIVERSAL:-0}"
APP_VERSION="${APP_VERSION:-}"
APP_BUILD_NUMBER="${APP_BUILD_NUMBER:-}"

resolve_package_version() {
    if [[ -f "${SCRIPT_DIR}/package.json" ]]; then
        sed -nE 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' "${SCRIPT_DIR}/package.json" | head -n 1
    fi
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --keep-cache)
            KEEP_BUILD_CACHE=1
            shift
            ;;
        --universal)
            UNIVERSAL=1
            shift
            ;;
        --version)
            if [[ $# -lt 2 ]]; then
                echo "Error: --version requires an argument." >&2
                exit 1
            fi
            APP_VERSION="$2"
            shift 2
            ;;
        --build-number)
            if [[ $# -lt 2 ]]; then
                echo "Error: --build-number requires an argument." >&2
                exit 1
            fi
            APP_BUILD_NUMBER="$2"
            shift 2
            ;;
        -h|--help)
            cat << 'USAGE'
Usage: ./build_app.sh [--keep-cache] [--universal] [--version <ver>] [--build-number <num>]

Builds DeskShelf.app using SwiftPM.
By default, intermediate build files, module caches, and SwiftPM caches are
written to a temporary directory and automatically deleted when the build exits.

Options:
  --keep-cache         Keep incremental build cache in ./.build (or set KEEP_BUILD_CACHE=1)
  --universal          Build a Universal binary (arm64 + x86_64) (or set UNIVERSAL=1)
  --version <ver>      Set CFBundleShortVersionString (defaults to package.json version)
  --build-number <num> Set CFBundleVersion (defaults to version)
  -h, --help           Show this help message
USAGE
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Run './build_app.sh --help' for usage." >&2
            exit 1
            ;;
    esac
done

if [[ -z "${APP_VERSION}" ]]; then
    APP_VERSION="$(resolve_package_version)"
fi
if [[ -z "${APP_VERSION}" ]]; then
    APP_VERSION="0.1.0"
fi
if [[ -z "${APP_BUILD_NUMBER}" ]]; then
    APP_BUILD_NUMBER="${APP_VERSION}"
fi

SWIFT_BUILD_ARGS=(-c release --disable-index-store)
SHOW_BIN_ARGS=(-c release)
if [[ "${UNIVERSAL}" == "1" ]]; then
    SWIFT_BUILD_ARGS+=(--arch arm64 --arch x86_64)
    SHOW_BIN_ARGS+=(--arch arm64 --arch x86_64)
fi
SCRATCH_DIR=""

cleanup() {
    if [[ -n "${SCRATCH_DIR}" && -d "${SCRATCH_DIR}" ]]; then
        rm -rf "${SCRATCH_DIR}"
    fi
}
trap cleanup EXIT

ARCH_LABEL="$( [[ "${UNIVERSAL}" == "1" ]] && echo "universal" || uname -m )"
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
    echo "==> Building ${APP_NAME} v${APP_VERSION} (release, ${ARCH_LABEL}, ephemeral build cache)..."
else
    echo "==> Building ${APP_NAME} v${APP_VERSION} (release, ${ARCH_LABEL}, keeping ./.build cache)..."
fi

swift build "${SWIFT_BUILD_ARGS[@]}"

BIN_PATH="$(swift build "${SHOW_BIN_ARGS[@]}" --show-bin-path)/${APP_NAME}"

echo "==> Creating ${BUNDLE_DIR} bundle..."
rm -rf "${BUNDLE_DIR}"
mkdir -p "${BUNDLE_DIR}/Contents/MacOS"
mkdir -p "${BUNDLE_DIR}/Contents/Resources"

cp "${BIN_PATH}" "${BUNDLE_DIR}/Contents/MacOS/${APP_NAME}"
chmod +x "${BUNDLE_DIR}/Contents/MacOS/${APP_NAME}"

ICON_SOURCE="${SCRIPT_DIR}/Assets/AppIcon.icns"
if [[ ! -f "${ICON_SOURCE}" && -x "${SCRIPT_DIR}/scripts/generate-icon.sh" && -f "${SCRIPT_DIR}/Assets/AppIconSource.png" ]]; then
    "${SCRIPT_DIR}/scripts/generate-icon.sh"
fi
if [[ -f "${ICON_SOURCE}" ]]; then
    cp "${ICON_SOURCE}" "${BUNDLE_DIR}/Contents/Resources/AppIcon.icns"
else
    echo "Warning: App icon not found at ${ICON_SOURCE}; bundle will use default macOS icon." >&2
fi

cat << PLIST > "${BUNDLE_DIR}/Contents/Info.plist"
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ja</string>
    <key>CFBundleExecutable</key>
    <string>DeskShelf</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.deskshelf.desktop</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DeskShelf</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD_NUMBER}</string>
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
touch "${BUNDLE_DIR}"

echo "==> Done! Built at: ${SCRIPT_DIR}/${BUNDLE_DIR}"
if [[ "${KEEP_BUILD_CACHE}" != "1" && -d "${SCRIPT_DIR}/.build" ]]; then
    echo "==> Note: Existing ./.build cache detected. Run 'bash clean.sh' to remove it."
fi
