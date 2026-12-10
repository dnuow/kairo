#!/usr/bin/env bash
set -euo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SET_DEFAULT_VIDEO=0
SET_DEFAULT_AUDIO=0
NO_PROMPT=0
MPV_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/mpv"
while [ "$#" -gt 0 ]; do
    case "$1" in
        --default-video) SET_DEFAULT_VIDEO=1 ;;
        --default-audio) SET_DEFAULT_AUDIO=1 ;;
        --default-media) SET_DEFAULT_VIDEO=1; SET_DEFAULT_AUDIO=1 ;;
        --no-prompt) NO_PROMPT=1 ;;
        --config-dir)
            [ "$#" -ge 2 ] && [ -n "$2" ] || { echo '--config-dir requires a path' >&2; exit 1; }
            MPV_DIR="$2"; shift ;;
        --help)
            echo 'Usage: bash install.sh [--config-dir PATH] [--no-prompt] [--default-video|--default-audio|--default-media]'
            exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 1 ;;
    esac
    shift
done
FONT_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/fonts/kairo"
APP_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
ICON_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor/256x256/apps"

echo "=============================================="
echo "  KAIRO Media Player - Linux Installer/Updater"
echo "=============================================="

SOURCE_ROOT="$SRC_DIR"
[ -f "$SOURCE_ROOT/scripts/kairo.lua" ] || SOURCE_ROOT="$SRC_DIR/.."
CFG_SRC="$SOURCE_ROOT/config"
MOD_SRC="$SOURCE_ROOT/kairo-modules"
for required in VERSION scripts/kairo.lua config/mpv-linux.conf config/input.conf kairo-modules/system/assets/apply-update.sh; do
    [ -s "$SOURCE_ROOT/$required" ] || { echo "Incomplete installation source: $required" >&2; exit 1; }
done
KAIRO_RELEASE_VERSION="$(tr -d '\r\n' < "$SOURCE_ROOT/VERSION")"
[[ "$KAIRO_RELEASE_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo 'Invalid VERSION file' >&2; exit 1; }
mkdir -p "$MPV_DIR"
MPV_DIR="$(cd "$MPV_DIR" && pwd -P)"
bash "$MOD_SRC/system/assets/apply-update.sh" --payload "$SOURCE_ROOT" --config-dir "$MPV_DIR" --expected-version "$KAIRO_RELEASE_VERSION"
mkdir -p "$MPV_DIR/kairo-shaders" "$MPV_DIR/fonts" "$MPV_DIR/screenshots" "$MPV_DIR/kairo-cache"
# These are bundled icon/sound banks, separate from the application module tree.
for bank in r5.9-navigation r6.2.3-universal-metal r5.8.6-resize; do
    if [ -d "$MOD_SRC/$bank" ]; then
        mkdir -p "$MPV_DIR/kairo-modules/$bank"
        cp -a "$MOD_SRC/$bank/." "$MPV_DIR/kairo-modules/$bank/"
    fi
done

if [ -d "$CFG_SRC/kairo-shaders" ]; then
    cp -a "$CFG_SRC/kairo-shaders/." "$MPV_DIR/kairo-shaders/"
fi

for asset in kairo.ico kairo.png kairo.svg; do
    [ -f "$CFG_SRC/$asset" ] && cp -f "$CFG_SRC/$asset" "$MPV_DIR/$asset"
done

cp -f "$CFG_SRC/mpv-linux.conf" "$MPV_DIR/mpv.conf.kairo-default"
if [ ! -e "$MPV_DIR/mpv.conf" ]; then
    cp -f "$CFG_SRC/mpv-linux.conf" "$MPV_DIR/mpv.conf"
else
    echo "Preserved existing $MPV_DIR/mpv.conf"
fi

cp -f "$CFG_SRC/input.conf" "$MPV_DIR/input.conf.kairo-default"
if [ ! -e "$MPV_DIR/input.conf" ]; then
    cp -f "$CFG_SRC/input.conf" "$MPV_DIR/input.conf"
else
    echo "Preserved existing $MPV_DIR/input.conf"
fi

FONT_SRC="$SOURCE_ROOT/fonts"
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
if [ -e "$MPV_DIR/kairo-runtime.json" ]; then
    RUNTIME_BACKUP="$(mktemp -d "$MPV_DIR/kairo-update-backups/runtime.XXXXXXXX")"
    cp -p "$MPV_DIR/kairo-runtime.json" "$RUNTIME_BACKUP/kairo-runtime.json"
fi
JSON_MPV_BIN="${MPV_BIN//\\/\\\\}"
JSON_MPV_BIN="${JSON_MPV_BIN//\"/\\\"}"
printf '{"version":"%s","variant":"linux","mpv":"%s"}\n' "$KAIRO_RELEASE_VERSION" "$JSON_MPV_BIN" > "$MPV_DIR/kairo-runtime.json"

# Desktop Entry quoted arguments require escaped metacharacters; %% is a literal %.
desktop_escape() {
    local value="$1"
    value="${value//\\/\\\\\\\\}"
    value="${value//\"/\\\\\"}"
    value="${value//\$/\\\\\$}"
    value="${value//\`/\\\\\`}"
    value="${value//%/%%}"
    printf '%s' "$value"
}
DESKTOP_MPV="$(desktop_escape "$MPV_BIN")"
DESKTOP_CONFIG="$(desktop_escape "$MPV_DIR")"

mkdir -p "$APP_DIR" "$ICON_DIR"
[ -f "$MPV_DIR/kairo.png" ] && cp -f "$MPV_DIR/kairo.png" "$ICON_DIR/kairo.png"
cat > "$APP_DIR/kairo.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=KAIRO Media Player
Comment=Studio media interface for mpv
Exec="$DESKTOP_MPV" "--config-dir=$DESKTOP_CONFIG" --player-operation-mode=pseudo-gui -- %U
Icon=kairo
Terminal=false
Categories=AudioVideo;Audio;Video;Player;TV;
MimeType=video/mp4;video/x-matroska;video/webm;video/x-msvideo;video/quicktime;video/mpeg;video/ogg;video/mp2t;video/x-flv;video/x-ms-wmv;video/3gpp;audio/aac;audio/aiff;audio/flac;audio/mp4;audio/mpeg;audio/ogg;audio/opus;audio/wav;audio/webm;audio/x-flac;audio/x-matroska;audio/x-ms-wma;audio/x-wav;
EOF

if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database "$APP_DIR" >/dev/null 2>&1 || true
fi

if [ "$NO_PROMPT" -eq 0 ] && [ "$SET_DEFAULT_VIDEO" -eq 0 ] && [ -t 0 ]; then
    read -r -p "Set KAIRO as your default video player? [y/N]: " REPLY_DEFAULT
    case "$REPLY_DEFAULT" in
        [yY]|[yY][eE][sS]) SET_DEFAULT_VIDEO=1 ;;
    esac
fi

if [ "$NO_PROMPT" -eq 0 ] && [ "$SET_DEFAULT_AUDIO" -eq 0 ] && [ -t 0 ]; then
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
if ! command -v python3 >/dev/null 2>&1; then
    if command -v pacman >/dev/null 2>&1; then MISSING+=("python")
    else MISSING+=("python3"); fi
fi
command -v curl >/dev/null 2>&1 || MISSING+=("curl")
if ! command -v zenity >/dev/null 2>&1 && ! command -v kdialog >/dev/null 2>&1; then
    MISSING+=("zenity")
fi

echo ""
echo "KAIRO $KAIRO_RELEASE_VERSION installed in $MPV_DIR (existing configuration, library, history, and preferences preserved)."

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
printf 'Launch with: %q --config-dir=%q --player-operation-mode=pseudo-gui\n' "$MPV_BIN" "$MPV_DIR"
