#!/usr/bin/env bash
set -euo pipefail
shopt -s nullglob

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRY_RUN=0
CLEAN_ALL=0

for arg in "$@"; do
    case "${arg}" in
        --dry-run)
            DRY_RUN=1
            ;;
        --all)
            CLEAN_ALL=1
            ;;
        -h|--help)
            cat << 'USAGE'
Usage: bash clean.sh [--dry-run] [--all]

Removes build artifacts and caches created for the DeskShelf project without
touching user settings (~/Library/Application Support/DeskShelf/shelves.json).

Default targets:
  - ./.build
  - ./.swiftpm
  - ~/Library/Developer/Xcode/DerivedData/DeskShelf-*
  - ~/Library/Developer/Xcode/DerivedData/mac-icon-fix-*
  - Temporary build directories (${TMPDIR:-/tmp}/deskshelf-build.*)

Options:
  --all      Also remove ./DeskShelf.app and SwiftPM user cache (~/Library/Caches/org.swift.swiftpm)
  --dry-run  Show targets and sizes without deleting anything
  -h, --help Show this help message
USAGE
            exit 0
            ;;
        *)
            echo "Unknown option: ${arg}" >&2
            echo "Run 'bash clean.sh --help' for usage." >&2
            exit 1
            ;;
    esac
done

TARGETS=()

add_if_exists() {
    local target="$1"
    if [[ -n "${target}" && "${target}" != "/" && -e "${target}" ]]; then
        TARGETS+=("${target}")
    fi
}

# Project-local build artifacts & caches
add_if_exists "${SCRIPT_DIR}/.build"
add_if_exists "${SCRIPT_DIR}/.swiftpm"

# Xcode DerivedData for this project (if opened in Xcode)
DERIVED_DATA_DIR="${HOME}/Library/Developer/Xcode/DerivedData"
if [[ -d "${DERIVED_DATA_DIR}" ]]; then
    for dir in "${DERIVED_DATA_DIR}"/DeskShelf-* "${DERIVED_DATA_DIR}"/mac-icon-fix-*; do
        add_if_exists "${dir}"
    done
fi

# Leftover temporary build directories (e.g., from interrupted builds)
BASE_TMP="${TMPDIR:-/tmp}"
for dir in "${BASE_TMP%/}"/deskshelf-build.*; do
    add_if_exists "${dir}"
done

if [[ "${CLEAN_ALL}" == "1" ]]; then
    add_if_exists "${SCRIPT_DIR}/DeskShelf.app"
    add_if_exists "${SCRIPT_DIR}/dist"
    add_if_exists "${HOME}/Library/Caches/org.swift.swiftpm"
fi

if [[ -z "${TARGETS+x}" || "${#TARGETS[@]}" -eq 0 ]]; then
    echo "==> No build artifacts or caches found. Already clean."
    exit 0
fi

TOTAL_KB=0
echo "==> Targets:"
for target in "${TARGETS[@]}"; do
    SIZE_HUMAN="$(du -sh "${target}" 2>/dev/null | awk '{print $1}' || true)"
    SIZE_KB="$(du -sk "${target}" 2>/dev/null | awk '{print $1}' || true)"
    TOTAL_KB=$((TOTAL_KB + ${SIZE_KB:-0}))
    printf "  %-8s %s\n" "${SIZE_HUMAN:-?}" "${target}"
done

if [[ "${TOTAL_KB}" -ge 1024 ]]; then
    TOTAL_DISPLAY="$((TOTAL_KB / 1024)) MB"
else
    TOTAL_DISPLAY="${TOTAL_KB} KB"
fi

if [[ "${DRY_RUN}" == "1" ]]; then
    echo "==> Dry run: would reclaim approx. ${TOTAL_DISPLAY}."
    exit 0
fi

for target in "${TARGETS[@]}"; do
    rm -rf "${target}"
done

echo "==> Cleaned! Reclaimed approx. ${TOTAL_DISPLAY}."
