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
while :; do
    stamp=$(stat -c %Y:%s "$file" 2>/dev/null || echo missing)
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
