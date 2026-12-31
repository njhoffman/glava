#!/usr/bin/env bash
# Feed pywal's (or wpgtk's) colors to glava, and again each time they change:
#
#   examples/pywal-colors.sh | glava --pipe=fg --pipe=bg
#
# fg is pywal's color4 and bg its color0 (the modules' outline color); WAL_FG and WAL_BG pick other indexes
# (0-15). WAL_COLORS names the colors file (default ~/.cache/wal/colors, one #rrggbb per line), and WAL_POLL
# the seconds between checks for a change (default 2). The script ends when glava does.
set -euo pipefail

file=${WAL_COLORS:-${XDG_CACHE_HOME:-$HOME/.cache}/wal/colors}
fg=${WAL_FG:-4} bg=${WAL_BG:-0}
poll=${WAL_POLL:-2}

# glava reads this script's output: tail holds the same pipe and ends when its reader does, even with nothing to write
# (it follows this file, which does not grow: uutils' tail looks at its reader only for a regular file)
watch=
if [[ -p /dev/stdout ]]; then
    tail -n 0 -f "${BASH_SOURCE[0]}" &
    watch=$!
fi
trap '[[ -z $watch ]] || kill "$watch" 2>/dev/null || true' EXIT
glava_gone() { [[ -n $watch ]] && ! kill -0 "$watch" 2>/dev/null; }

emit() {
    local colors=()
    mapfile -t colors < "$file" || return 0
    local f=${colors[fg]:-} b=${colors[bg]:-}
    if [[ $f =~ ^#[0-9a-fA-F]{6}$ && $b =~ ^#[0-9a-fA-F]{6}$ ]]; then
        printf 'fg = %s\nbg = %s\n' "$f" "$b"
    else
        echo "pywal-colors: no #rrggbb at lines $((fg + 1)) and $((bg + 1)) of $file" >&2
    fi
}

last=
while ! glava_gone; do
    # %.Y: with the fraction, for two changes within a second
    stamp=$(stat -c %.Y:%s "$file" 2>/dev/null || echo missing)
    if [[ $stamp != "$last" ]]; then
        if [[ $stamp == missing ]]; then
            echo "pywal-colors: waiting for $file" >&2
        else
            emit
        fi
        last=$stamp
    fi
    sleep "$poll"
done
