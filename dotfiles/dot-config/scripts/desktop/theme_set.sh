#!/usr/bin/env bash
# theme_set.sh — the one front door for changing the theme.
#
# Usage: theme_set.sh <mode> [--image IMG] [--no-reload]
#
#   <slug>            a premade theme, themes/<slug>.json
#   wallpaper         Material colours from the wallpaper (matugen, dark)
#   wallpaper-light   the same, light
#   match             the premade theme closest to the wallpaper
#                     (themectl match; light themes only for a bright wallpaper)
#
# IMG defaults to the applied wallpaper. Used by the theme picker
# (quickshell/themes), qs_menu.sh and wallpaper_split.sh. theme_apply.sh does
# the actual writing of every app's colours.

set -uo pipefail

DIR="$HOME/.config/scripts/desktop"

mode=""
image=""
extra=()
while [ $# -gt 0 ]; do
    case "$1" in
        --image)     image="${2:-}"; shift 2 ;;
        --image=*)   image="${1#*=}"; shift ;;
        --no-reload) extra+=(--no-reload); shift ;;
        *)           mode="$1"; shift ;;
    esac
done

if [ -z "$mode" ]; then
    echo "Usage: theme_set.sh <slug|wallpaper|wallpaper-light|match> [--image IMG] [--no-reload]" >&2
    exit 2
fi

fail() {
    echo "theme_set.sh: $*" >&2
    notify-send -u critical -a "Theme" "Theme" "$*" 2> /dev/null || true
    exit 1
}

# Written by wallpaper_split.sh; the active centre split is the fallback for
# wallpapers applied before that file existed.
if [ -z "$image" ]; then
    image=$(cat "$HOME/.cache/wallpaper/current" 2> /dev/null)
    [ -f "$image" ] || image="$DIR/WallpaperSplitter/center.png"
fi

case "$mode" in
    wallpaper | wallpaper-light)
        [ -f "$image" ] || fail "no wallpaper to take colours from"
        matugen_mode=dark
        [ "$mode" = wallpaper-light ] && matugen_mode=light
        err=$(bash "$DIR/matugen_apply.sh" "$image" "$matugen_mode" 2>&1) || fail "${err:-matugen failed}"
        exec bash "$DIR/theme_apply.sh" "$mode" "${extra[@]}"
        ;;
    match)
        [ -f "$image" ] || fail "no wallpaper to match"
        errf=$(mktemp)
        slug=$(bash "$DIR/themectl.sh" match "$image" 2> "$errf")
        status=$?
        err=$(tail -n 1 "$errf")
        rm -f "$errf"
        [ $status -eq 0 ] && [ -n "$slug" ] || fail "auto-match failed: ${err:-no theme picked}"
        exec bash "$DIR/theme_apply.sh" "$slug" --as match "${extra[@]}"
        ;;
    *)
        exec bash "$DIR/theme_apply.sh" "$mode" "${extra[@]}"
        ;;
esac
