#!/usr/bin/env bash
# Application-only staged update. Bash 4+ and GNU tar/coreutils; no installer is executed.
set -euo pipefail
fail() { printf 'KAIRO update: %s\n' "$*" >&2; exit 1; }
payload_root=''
archive=''
config=''
expected=''
minimum=''
require_closed=0
while [ "$#" -gt 0 ]; do
    case "$1" in
        --payload|--archive|--config-dir|--expected-version|--minimum-version)
            [ "$#" -ge 2 ] && [ -n "$2" ] || fail "$1 needs a value"
            case "$1" in
                --payload) payload_root="$2" ;;
                --archive) archive="$2" ;;
                --config-dir) config="$2" ;;
                --expected-version) expected="${2#v}" ;;
                --minimum-version) minimum="${2#v}" ;;
            esac
            shift ;;
        --require-closed) require_closed=1 ;;
        *) fail "Unknown option: $1" ;;
    esac
    shift
done
[ -n "$config" ] && [ -d "$config" ] || fail 'Supply the existing mpv directory with --config-dir'
[ ! -L "$config" ] || fail 'Linked configuration directories are not supported'
if { [ -z "$payload_root" ] && [ -z "$archive" ]; } || { [ -n "$payload_root" ] && [ -n "$archive" ]; }; then
    fail 'Supply exactly one --payload directory or --archive file'
fi
if [ -n "$expected" ]; then [[ "$expected" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'Invalid expected version'; fi
if [ -n "$minimum" ]; then [[ "$minimum" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'Invalid minimum version'; fi
config="$(cd "$config" && pwd -P)"
closed_check() {
    if [ "$require_closed" -eq 1 ]; then
        command -v pgrep >/dev/null || fail 'pgrep is needed to check that mpv is closed'
        if pgrep -x mpv >/dev/null || pgrep -x kairo-tray >/dev/null || pgrep -x kairo-sound >/dev/null; then
            fail 'Close mpv/KAIRO and its tray icon before applying the PC update. No process was stopped.'
        fi
    fi
}
closed_check
for relative in scripts scripts/kairo.lua kairo-modules kairo-modules/system kairo-modules/r6.5-system kairo-update-backups; do
    [ ! -L "$config/$relative" ] || fail "Linked installation path: $relative"
done
for relative in scripts kairo-modules kairo-modules/system kairo-modules/r6.5-system kairo-update-backups; do
    if [ -e "$config/$relative" ] && [ ! -d "$config/$relative" ]; then fail "Expected a directory: $relative"; fi
done
if [ -e "$config/scripts/kairo.lua" ] && [ ! -f "$config/scripts/kairo.lua" ]; then fail 'Existing loader is not a regular file'; fi

# Set incoming, loader and version only after validating the payload tree.
validate_payload() {
    local base="$1" canonical="$1/kairo-modules/system" legacy="$1/kairo-modules/r6.5-system" module relative
    [ ! -L "$base" ] && [ ! -L "$base/scripts" ] && [ ! -L "$base/kairo-modules" ] || fail 'Linked payload parent path'
    if [ -d "$canonical" ] && [ ! -d "$legacy" ]; then incoming="$canonical"
    elif [ -d "$legacy" ] && [ ! -d "$canonical" ]; then incoming="$legacy"
    else fail 'Payload must contain exactly one KAIRO module tree'; fi
    [ ! -L "$incoming" ] && [ -z "$(find "$incoming" -type l -print -quit)" ] || fail 'Payload contains a linked module path'
    loader="$base/scripts/kairo.lua"
    [ ! -L "$loader" ] && [ -s "$loader" ] && [ -f "$loader" ] || fail 'Payload loader is missing'
    [ -s "$incoming/core/bootstrap.lua" ] || fail 'Payload bootstrap is missing'
    version="$(sed -n "s/^KAIRO_VERSION[[:space:]]*=[[:space:]]*['\"]\([0-9][0-9.]*\)['\"].*$/\1/p" "$incoming/core/bootstrap.lua")"
    [[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 'Invalid payload version'
    [ "$(printf '%s\n' "$version" 0.6.10 | sort -V | tail -n 1)" = "$version" ] || fail 'A system-layout release 0.6.10 or later is required'
    if [ -n "$expected" ] && [ "$version" != "$expected" ]; then fail "Payload version $version does not match $expected"; fi
    if [ "$incoming" = "$legacy" ]; then
        [ -f "$incoming/.kairo-system-bridge" ] && [ "$(tr -d '\r\n' < "$incoming/.kairo-system-bridge")" = "$version" ] || fail 'Invalid legacy migration marker'
    fi
    local modules=()
    mapfile -t modules < <(sed -n '/^local modules = {/,/^}/p' "$loader" | sed 's/--.*$//' | grep -oE "'[^']+'" | tr -d "'")
    [ "${#modules[@]}" -gt 0 ] || fail 'No readable loader module inventory'
    for module in "${modules[@]}"; do
        [[ "$module" =~ ^[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*$ ]] || fail 'Invalid loader module path'
        [ -s "$incoming/$module.lua" ] && [ -f "$incoming/$module.lua" ] || fail "Missing loader module: $module.lua"
    done
    for relative in settings/descriptions_data.lua locales/pt_help.lua assets/kairo-tray.exe assets/kairo-sound.exe assets/apply-update.ps1 assets/apply-update.sh; do
        [ -s "$incoming/$relative" ] && [ -f "$incoming/$relative" ] || fail "Missing required update file: $relative"
    done
    if [ -f "$incoming/system/window_icon.lua" ] && grep -Fq 'kairo-drag.exe' "$incoming/system/window_icon.lua"; then
        [ -s "$incoming/assets/kairo-drag.exe" ] && [ -f "$incoming/assets/kairo-drag.exe" ] || fail 'Missing required update file: assets/kairo-drag.exe'
    fi
}

lock="$config/.kairo-update.lock"
owner="bash-$$-$RANDOM-$RANDOM"
# Lock the directory inode. A killed updater cannot leave this lock held.
# Keep the token file for older helpers that use noclobber without flock.
exec 9< "$config"
command -v flock >/dev/null || fail '[MISSING_FILE] Install flock (util-linux) to update'
flock -w 1 9 || fail '[UPDATE_LOCK] Another updater is active'
if [ -e "$lock" ] || [ -L "$lock" ]; then
    [ -f "$lock" ] && [ ! -L "$lock" ] || fail '[LOCK_INVALID] Unexpected lock path'
    old="$(head -c 128 "$lock")"
    if [[ "$old" =~ ^bash-([0-9]+)-[0-9]+-[0-9]+$ ]]; then
        pid="${BASH_REMATCH[1]}"
        if kill -0 "$pid" 2>/dev/null || [ -d "/proc/$pid" ]; then fail '[UPDATE_LOCK] An updater may still be active'; fi
    else
        fail '[LOCK_INVALID] Unknown update lock'
    fi
    rm -- "$lock"
fi
if ! (set -o noclobber; printf '%s\n' "$owner" > "$lock") 2>/dev/null; then fail '[UPDATE_LOCK] Another updater is active'; fi
stage=''
backup=''
transaction=0
committed=0
names=(system r6.5-system kairo.lua)
lives=("$config/kairo-modules/system" "$config/kairo-modules/r6.5-system" "$config/scripts/kairo.lua")
installed=(0 0 0)
cleanup() {
    local status=$? restored=1 i
    trap - EXIT HUP INT TERM
    if [ "$transaction" -eq 1 ] && [ "$committed" -eq 0 ]; then
        for i in 0 1 2; do
            if [ "${installed[$i]}" -eq 1 ]; then rm -rf -- "${lives[$i]}" || restored=0; fi
            if [ -e "$backup/${names[$i]}" ]; then mv -T -- "$backup/${names[$i]}" "${lives[$i]}" || restored=0; fi
        done
        if [ "$restored" -eq 1 ]; then rm -f -- "$backup/.pending"; printf 'KAIRO update: previous application files restored.\n' >&2
        else printf 'KAIRO update: [RESTORE_FAILED] restoration blocked; preserve backup %s and staging %s\n' "$backup" "$stage" >&2; status=1; fi
    fi
    if [ -n "$stage" ] && [ "$restored" -eq 1 ]; then rm -rf -- "$stage" || status=1; fi
    if [ -f "$lock" ] && [ ! -L "$lock" ] && [ "$(cat "$lock" 2>/dev/null)" = "$owner" ]; then rm -f -- "$lock" || status=1; fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
# Replay only our own unfinished transaction. Do not guess among backups.
pending=()
for dir in "$config"/kairo-update-backups/update-*; do
    [[ "${dir##*/}" =~ ^update-[0-9]+\.[0-9]+\.[0-9]+\.[a-zA-Z0-9]{8}$ ]] || continue
    [ ! -L "$dir" ] && [ -f "$dir/.pending" ] && pending+=("$dir")
done
[ "${#pending[@]}" -le 1 ] || fail '[RESTORE_FAILED] Multiple interrupted updates'
if [ "${#pending[@]}" -eq 1 ]; then
    dir="${pending[0]}"
    if [ ! -s "${lives[0]}/core/bootstrap.lua" ] || [ ! -s "${lives[2]}" ]; then
        for i in 0 1 2; do
            saved="$dir/${names[$i]}"
            [ ! -L "$saved" ] || fail '[RESTORE_FAILED] Linked backup'
            [ -e "$saved" ] || continue
            if [ -e "${lives[$i]}" ]; then
                dest="$dir/interrupted-${names[$i]}"
                [ ! -e "$dest" ] && [ ! -L "$dest" ] && mv -T -- "${lives[$i]}" "$dest" || fail '[RESTORE_FAILED] Cannot save partial update'
            fi
            mv -T -- "$saved" "${lives[$i]}" || fail '[RESTORE_FAILED] Cannot recover backup'
        done
        echo 'KAIRO restored an interrupted update.'
    fi
    rm -- "$dir/.pending"
fi
if [ "$require_closed" -eq 1 ] && [ ! -f "$config/scripts/kairo.lua" ]; then fail 'This PC payload updates an existing KAIRO installation'; fi
stage="$(mktemp -d "$config/.kairo-update.XXXXXXXX")"
mkdir -p "$stage/payload"
if [ -n "$archive" ]; then
    [ -s "$archive" ] && [ -f "$archive" ] || fail 'Archive is missing or empty'
    cp -- "$archive" "$stage/update.tar.gz"
    tar --quoting-style=escape -tzf "$stage/update.tar.gz" > "$stage/names" 2> "$stage/tar-error" || fail 'Archive cannot be read completely'
    tar --quoting-style=escape -tvzf "$stage/update.tar.gz" > "$stage/details" 2> "$stage/tar-error" || fail 'Archive types cannot be read'
    mapfile -t archive_names < "$stage/names"
    mapfile -t details < "$stage/details"
    [ "${#archive_names[@]}" -gt 0 ] && [ "${#archive_names[@]}" -eq "${#details[@]}" ] || fail 'Invalid archive inventory'
    declare -A seen=()
    for i in "${!archive_names[@]}"; do
        name="${archive_names[$i]}"; kind="${details[$i]:0:1}"
        [[ "$kind" == '-' || "$kind" == d ]] || fail 'Archive links and special files are not supported'
        [[ "$name" != /* ]] || fail 'Absolute archive path'
        name="${name#./}"; name="${name%/}"
        if [[ "$name" == '.' || -z "$name" ]]; then [ "$kind" = d ] || fail 'Invalid archive root'; continue; fi
        [[ "$name" =~ ^[A-Za-z0-9_./-]+$ ]] && [[ ! "$name" =~ (^|/)\.\.?(/|$) ]] && [[ "$name" != *//* ]] || fail 'Unsafe archive path'
        key="${name,,}"; [ -z "${seen[$key]+exists}" ] || fail 'Duplicate archive path'; seen["$key"]=1
        case "$name" in
            scripts|kairo-modules|kairo-modules/system|kairo-modules/r6.5-system) [ "$kind" = d ] || fail 'Invalid parent directory' ;;
            scripts/kairo.lua) [ "$kind" = '-' ] || fail 'Invalid loader entry' ;;
            kairo-modules/system/*|kairo-modules/r6.5-system/*) ;;
            *) fail 'Archive contains files outside the KAIRO application' ;;
        esac
    done
    tar --no-same-owner --no-same-permissions -xzf "$stage/update.tar.gz" -C "$stage/payload" || fail 'Archive extraction failed'
else
    [ -d "$payload_root" ] || fail 'Payload directory is missing'
    validate_payload "$payload_root"
    mkdir -p "$stage/payload/scripts" "$stage/payload/kairo-modules"
    cp -- "$loader" "$stage/payload/scripts/kairo.lua"
    cp -a -- "$incoming" "$stage/payload/kairo-modules/system"
fi
validate_payload "$stage/payload"
# Never downgrade below the minimum requested version or the installed release.
floor="$minimum"
installed_boot="$config/kairo-modules/system/core/bootstrap.lua"
if [ -f "$installed_boot" ]; then
    installed_ver="$(sed -n "s/^KAIRO_VERSION[[:space:]]*=[[:space:]]*['\"]\([0-9][0-9.]*\)['\"].*$/\1/p" "$installed_boot")"
    if [[ "$installed_ver" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        if [ -z "$floor" ] || [ "$(printf '%s\n' "$floor" "$installed_ver" | sort -V | tail -n 1)" = "$installed_ver" ]; then
            floor="$installed_ver"
        fi
    fi
fi
if [ -n "$floor" ] && [ "$(printf '%s\n' "$version" "$floor" | sort -V | tail -n 1)" != "$version" ]; then
    fail '[OLDER_BUILD] The installed build is newer than this patch.'
fi
# Read only the version and numeric timestamp from generated build metadata.
build_time() {
    local metadata="$1/build-info.json" v
    [ -f "$metadata" ] || return 0
    v=$(sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([0-9.]*\)".*/\1/p' "$metadata")
    [ "$v" = "$version" ] || return 0
    sed -n 's/.*"source_epoch"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' "$metadata"
}
old_time=$(build_time "$config/kairo-modules/system")
new_time=$(build_time "$incoming")
if [[ "$old_time" =~ ^[0-9]+$ && "$new_time" =~ ^[1-9][0-9]*$ ]] && [ "$old_time" -gt "$new_time" ]; then
    fail '[OLDER_BUILD] The installed build is newer than this patch.'
fi
rm -f -- "$incoming/.kairo-system-bridge"
closed_check
mkdir -p "$config/scripts" "$config/kairo-modules" "$config/kairo-update-backups"
backup="$(mktemp -d "$config/kairo-update-backups/update-$version.XXXXXXXX")"
: > "$backup/.pending"
transaction=1
for i in 0 1 2; do
    if [ -e "${lives[$i]}" ]; then mv -T -- "${lives[$i]}" "$backup/${names[$i]}"; fi
done
mv -T -- "$incoming" "${lives[0]}"
installed[0]=1
mv -T -- "$loader" "${lives[2]}"
installed[2]=1
committed=1
rm -- "$backup/.pending"
printf 'KAIRO %s application installed in %s. Previous application files: %s\n' "$version" "$config" "$backup"
# Only remove known, unchanged distribution artwork after the commit.
retire_icons() {
    local root="$config/kairo-modules" file hash rel
    local assets="$root/system/assets"
    [[ -f "$assets/retired-icons.sha256" && -f "$assets/utility-icons-v1.bgra" ]] || return 0
    [[ "$(sha256sum < "$assets/retired-icons.sha256")" == '8eb0918c2cc765af28bc66507abcfaa2c8a6aa422e13b682e213d8e37e24d803  -' ]] || return 0
    [[ "$(sha256sum < "$assets/utility-icons-v1.bgra")" == 'cd02954c25831492d79a6c0760122c8c579e68d68da34f5179ee68ffb2fd4fc6  -' ]] || return 0
    [[ $(stat -c %s "$assets/control-icons-v6.bgra") == 17268736 &&
       $(stat -c %s "$assets/navigation-icons-v2.bgra") == 13485664 &&
       $(stat -c %s "$assets/sharing-icons-v1.bgra") == 4379648 ]] || return 0
    while read -r hash rel; do
        file="$root/$rel"
        [[ -f "$file" && ! -L "$file" ]] || continue
        [[ "$(realpath -e -- "$file")" == "$file" ]] || continue
        if [[ "$(sha256sum < "$file")" == "$hash  -" ]]; then rm -f -- "$file"; fi
    done < "$assets/retired-icons.sha256"
}
retire_icons || printf 'Skipped optional icon cleanup.\n' >&2
# The calling mpv updater/full Linux installer owns its runtime JSON marker.
