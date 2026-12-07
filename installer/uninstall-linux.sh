#!/usr/bin/env bash
set -euo pipefail

MPV_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/mpv"
FONT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/kairo"
APP_FILE="${XDG_DATA_HOME:-$HOME/.local/share}/applications/kairo.desktop"
ICON_FILE="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps/kairo.png"

rm -f "$MPV_DIR/scripts/kairo.lua" "$APP_FILE" "$ICON_FILE"
rm -rf "$MPV_DIR/kairo-modules" "$FONT_DIR"

if command -v fc-cache >/dev/null 2>&1; then
    fc-cache -f >/dev/null 2>&1 || true
fi

echo "KAIRO uninstalled. Your personal library, history, preferences, and media files in $MPV_DIR were preserved."
