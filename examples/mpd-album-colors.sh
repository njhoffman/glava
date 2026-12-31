#!/usr/bin/env bash
# A color per album playing in MPD: each album gets its own hue, the same one every time it plays.
#
#   examples/mpd-album-colors.sh | glava --pipe=fg
#
# Needs mpc (MPD_HOST and MPD_PORT apply as they do to mpc). ALBUM_SATURATION and ALBUM_VALUE (0-1, defaults
# 0.6 and 0.85) set how vivid and how bright the color is. The script ends when glava does, or MPD goes away.
set -euo pipefail
command -v mpc >/dev/null || { echo "mpd-album-colors: needs mpc" >&2; exit 1; }

sat=${ALBUM_SATURATION:-0.6} val=${ALBUM_VALUE:-0.85}

# album_color ARTIST|ALBUM: #rrggbb with a hue from the text's checksum
album_color() {
    local sum
    sum=$(printf '%s' "$1" | cksum | cut -d' ' -f1)
    awk -v h="$((sum % 360))" -v s="$sat" -v v="$val" 'function abs(a) { return a < 0 ? -a : a } BEGIN {
        c = v * s; x = c * (1 - abs((h / 60) % 2 - 1)); m = v - c
        if (h < 60)       { r = c; g = x; b = 0 } else if (h < 120) { r = x; g = c; b = 0 }
        else if (h < 180) { r = 0; g = c; b = x } else if (h < 240) { r = 0; g = x; b = c }
        else if (h < 300) { r = x; g = 0; b = c } else              { r = c; g = 0; b = x }
        printf "#%02x%02x%02x\n", (r + m) * 255 + 0.5, (g + m) * 255 + 0.5, (b + m) * 255 + 0.5
    }'
}

last=
while :; do
    song=$(mpc current -f '%albumartist%#|%album%' 2>/dev/null || true) # a bare | is "or" to mpc
    [[ $song == '|'* ]] && song=$(mpc current -f '%artist%#|%album%' 2>/dev/null || true)
    if [[ -n $song && $song != "$last" ]]; then
        printf 'fg = %s\n' "$(album_color "$song")"
        last=$song
    fi
    mpc idle player >/dev/null || exit 0 # MPD went away
done
