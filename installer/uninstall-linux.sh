#!/usr/bin/env bash
set -euo pipefail

MPV_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/mpv"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --config-dir)
            [ "$#" -ge 2 ] && [ -n "$2" ] || { echo '--config-dir requires a path' >&2; exit 1; }
            MPV_DIR="$2"; shift ;;
        --help) echo 'Usage: bash uninstall.sh [--config-dir PATH]'; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done
FONT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/kairo"
APP_FILE="${XDG_DATA_HOME:-$HOME/.local/share}/applications/kairo.desktop"
ICON_FILE="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps/kairo.png"

rm -f "$MPV_DIR/scripts/kairo.lua" "$MPV_DIR/kairo-runtime.json" "$APP_FILE" "$ICON_FILE"
# Remove only KAIRO-owned code/asset banks. Keep unrelated mpv modules and backups.
# r6.5-system is an explicit cleanup path for installations predating 0.6.10.
rm -rf "$MPV_DIR/kairo-modules/system" "$MPV_DIR/kairo-modules/r6.5-system" \
    "$MPV_DIR/kairo-modules/r5.9-navigation" "$MPV_DIR/kairo-modules/r6.2.3-universal-metal" \
    "$MPV_DIR/kairo-modules/r5.8.6-resize" "$FONT_DIR"

if command -v fc-cache >/dev/null 2>&1; then
    fc-cache -f >/dev/null 2>&1 || true
fi

echo "KAIRO uninstalled. Your personal library, history, preferences, and media files in $MPV_DIR were preserved."
