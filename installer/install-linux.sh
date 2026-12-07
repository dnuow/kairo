#!/usr/bin/env bash
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SET_DEFAULT_VIDEO=0
SET_DEFAULT_AUDIO=0
for arg in "$@"; do
    case "$arg" in
        --default-video) SET_DEFAULT_VIDEO=1 ;;
        --default-audio) SET_DEFAULT_AUDIO=1 ;;
        --default-media) SET_DEFAULT_VIDEO=1; SET_DEFAULT_AUDIO=1 ;;
    esac
done
MPV_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/mpv"
FONT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/kairo"
APP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps"

IS_UPDATE=0
if [ -f "$MPV_DIR/scripts/kairo.lua" ] || [ -f "$MPV_DIR/kairo-runtime.json" ]; then
    IS_UPDATE=1
fi

echo "=============================================="
if [ "$IS_UPDATE" -eq 1 ]; then
    echo "  KAIRO Media Player - Linux Updater"
else
    echo "  KAIRO Media Player - Linux Installer"
fi
echo "=============================================="

mkdir -p "$MPV_DIR/scripts" "$MPV_DIR/kairo-modules" "$MPV_DIR/kairo-shaders" "$MPV_DIR/fonts" "$MPV_DIR/screenshots" "$MPV_DIR/kairo-cache"

if [ "$IS_UPDATE" -eq 1 ]; then
    STAMP="$(date +%Y%m%d-%H%M%S)"
    BACKUP_DIR="$MPV_DIR/kairo-update-backups/backup-$STAMP"
    mkdir -p "$BACKUP_DIR"
    for item in mpv.conf input.conf scripts kairo-modules/r6.5-system; do
        if [ -e "$MPV_DIR/$item" ]; then
            mkdir -p "$BACKUP_DIR/$(dirname "$item")"
            cp -a "$MPV_DIR/$item" "$BACKUP_DIR/$item"
        fi
    done
    echo "Backed up previous config to $BACKUP_DIR"
fi

rm -rf "$MPV_DIR/kairo-modules/r6.5-system" "$MPV_DIR/kairo-modules/r5.8.6-resize/assets/icons" "$MPV_DIR/kairo-modules/r6.2.1-music-refinement/assets/controls"

if [ -f "$SRC_DIR/scripts/kairo.lua" ]; then
    cp -f "$SRC_DIR/scripts/kairo.lua" "$MPV_DIR/scripts/kairo.lua"
elif [ -f "$SRC_DIR/../scripts/kairo.lua" ]; then
    cp -f "$SRC_DIR/../scripts/kairo.lua" "$MPV_DIR/scripts/kairo.lua"
fi

MOD_SRC="$SRC_DIR/kairo-modules"
[ -d "$MOD_SRC" ] || MOD_SRC="$SRC_DIR/../kairo-modules"
if [ -d "$MOD_SRC" ]; then
    cp -a "$MOD_SRC/." "$MPV_DIR/kairo-modules/"
fi

CFG_SRC="$SRC_DIR/config"
[ -d "$CFG_SRC" ] || CFG_SRC="$SRC_DIR/../config"

if [ -d "$CFG_SRC/kairo-shaders" ]; then
    cp -a "$CFG_SRC/kairo-shaders/." "$MPV_DIR/kairo-shaders/"
fi

for asset in kairo.ico kairo.png kairo.svg; do
    [ -f "$CFG_SRC/$asset" ] && cp -f "$CFG_SRC/$asset" "$MPV_DIR/$asset"
done

if [ "$IS_UPDATE" -eq 0 ] || [ ! -f "$MPV_DIR/mpv.conf" ]; then
    if [ -f "$CFG_SRC/mpv-linux.conf" ]; then
        cp -f "$CFG_SRC/mpv-linux.conf" "$MPV_DIR/mpv.conf"
    elif [ -f "$CFG_SRC/mpv.conf" ]; then
        grep -v '^gpu-api=d3d11' "$CFG_SRC/mpv.conf" > "$MPV_DIR/mpv.conf"
    fi
else
    grep -q '^osd-fonts-dir=' "$MPV_DIR/mpv.conf" || printf '\nosd-fonts-dir=~~/fonts\n' >> "$MPV_DIR/mpv.conf"
    grep -q '^sub-fonts-dir=' "$MPV_DIR/mpv.conf" || printf 'sub-fonts-dir=~~/fonts\n' >> "$MPV_DIR/mpv.conf"
    echo "Preserved existing $MPV_DIR/mpv.conf"
fi

if [ "$IS_UPDATE" -eq 0 ] || [ ! -f "$MPV_DIR/input.conf" ]; then
    [ -f "$CFG_SRC/input.conf" ] && cp -f "$CFG_SRC/input.conf" "$MPV_DIR/input.conf"
else
    echo "Preserved existing $MPV_DIR/input.conf"
fi

FONT_SRC="$SRC_DIR/fonts"
[ -d "$FONT_SRC" ] || FONT_SRC="$CFG_SRC/fonts"
if [ -d "$FONT_SRC" ]; then
    mkdir -p "$FONT_DIR"
    cp -f "$FONT_SRC"/*.ttf "$MPV_DIR/fonts/" 2>/dev/null || true
    cp -f "$FONT_SRC"/*.otf "$MPV_DIR/fonts/" 2>/dev/null || true
    cp -f "$FONT_SRC"/*.ttf "$FONT_DIR/" 2>/dev/null || true
    cp -f "$FONT_SRC"/*.otf "$FONT_DIR/" 2>/dev/null || true
    if command -v fc-cache >/dev/null 2>&1; then
        fc-cache -f "$FONT_DIR" >/dev/null 2>&1 || true
    fi
fi

MPV_BIN="$(command -v mpv || echo mpv)"
printf '{"version":"0.6.7","mpv":"%s"}\n' "$MPV_BIN" > "$MPV_DIR/kairo-runtime.json"

mkdir -p "$APP_DIR" "$ICON_DIR"
[ -f "$MPV_DIR/kairo.png" ] && cp -f "$MPV_DIR/kairo.png" "$ICON_DIR/kairo.png"
cat > "$APP_DIR/kairo.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=KAIRO Media Player
Comment=Studio media interface for mpv
Exec=$MPV_BIN --player-operation-mode=pseudo-gui -- %U
Icon=kairo
Terminal=false
Categories=AudioVideo;Audio;Video;Player;TV;
MimeType=video/mp4;video/x-matroska;video/webm;video/x-msvideo;video/quicktime;video/mpeg;video/ogg;video/mp2t;video/x-flv;video/x-ms-wmv;video/3gpp;audio/aac;audio/aiff;audio/flac;audio/mp4;audio/mpeg;audio/ogg;audio/opus;audio/wav;audio/webm;audio/x-flac;audio/x-matroska;audio/x-ms-wma;audio/x-wav;
EOF

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APP_DIR" >/dev/null 2>&1 || true
fi

if [ "$SET_DEFAULT_VIDEO" -eq 0 ] && [ -t 0 ]; then
    read -r -p "Set KAIRO as your default video player? [y/N]: " REPLY_DEFAULT
    case "$REPLY_DEFAULT" in
        [yY]|[yY][eE][sS]) SET_DEFAULT_VIDEO=1 ;;
    esac
fi

if [ "$SET_DEFAULT_AUDIO" -eq 0 ] && [ -t 0 ]; then
    read -r -p "Set KAIRO as your default audio player? [y/N]: " REPLY_AUDIO
    case "$REPLY_AUDIO" in
        [yY]|[yY][eE][sS]) SET_DEFAULT_AUDIO=1 ;;
    esac
fi

if [ "$SET_DEFAULT_VIDEO" -eq 1 ]; then
    if command -v xdg-mime >/dev/null 2>&1; then
        xdg-mime default kairo.desktop video/mp4 video/x-matroska video/webm video/x-msvideo video/quicktime video/mpeg video/ogg video/mp2t video/x-flv video/x-ms-wmv video/3gpp
        echo "Registered KAIRO as the default video player."
    else
        echo "xdg-mime not found; set KAIRO Media Player as default in your desktop settings."
    fi
fi

if [ "$SET_DEFAULT_AUDIO" -eq 1 ]; then
    if command -v xdg-mime >/dev/null 2>&1; then
        xdg-mime default kairo.desktop audio/aac audio/aiff audio/flac audio/mp4 audio/mpeg audio/ogg audio/opus audio/wav audio/webm audio/x-flac audio/x-matroska audio/x-ms-wma audio/x-wav
        echo "Registered KAIRO as the default audio player."
    else
        echo "xdg-mime not found; set KAIRO Media Player as default in your desktop settings."
    fi
fi

MISSING=()
for dep in mpv ffmpeg yt-dlp; do
    command -v "$dep" >/dev/null 2>&1 || MISSING+=("$dep")
done
if ! command -v zenity >/dev/null 2>&1 && ! command -v kdialog >/dev/null 2>&1; then
    MISSING+=("zenity")
fi

echo ""
if [ "$IS_UPDATE" -eq 1 ]; then
    echo "KAIRO updated in $MPV_DIR (library, history, and preferences preserved)."
else
    echo "KAIRO installed to $MPV_DIR."
fi

if [ "${#MISSING[@]}" -gt 0 ]; then
    echo ""
    echo "Recommended packages not found in PATH: ${MISSING[*]}"
    if command -v pacman >/dev/null 2>&1; then
        echo "  sudo pacman -S ${MISSING[*]}"
    elif command -v apt >/dev/null 2>&1; then
        echo "  sudo apt install ${MISSING[*]}"
    elif command -v dnf >/dev/null 2>&1; then
        echo "  sudo dnf install ${MISSING[*]}"
    elif command -v zypper >/dev/null 2>&1; then
        echo "  sudo zypper install ${MISSING[*]}"
    fi
fi
echo ""
echo "Launch with: mpv --player-operation-mode=pseudo-gui"
