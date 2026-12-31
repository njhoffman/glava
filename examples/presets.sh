#!/usr/bin/env bash
# Switch every running glava between configuration presets without restarting it.
#
# Keep each preset as a configuration directory under ~/.config/glava-presets (a copy made with
# `glava --config-dir ~/.config/glava-presets/NAME --copy-config`, edited), and start glava on the link this
# script moves:
#
#   glava --config-dir ~/.config/glava-presets/current -d
#   examples/presets.sh radial-red     # point current at radial-red and reload (SIGUSR1)
#   examples/presets.sh                # list the presets, marking the current one
#
# GLAVA_PRESETS names another presets directory.
set -euo pipefail

dir=${GLAVA_PRESETS:-${XDG_CONFIG_HOME:-$HOME/.config}/glava-presets}
[[ -d $dir ]] || { echo "presets: no $dir; make one preset directory per configuration there" >&2; exit 1; }

if (( $# == 0 )); then
    current=$(readlink "$dir/current" 2>/dev/null || true)
    for p in "$dir"/*/; do
        p=${p%/}; p=${p##*/}
        [[ $p == current ]] && continue
        if [[ $p == "$current" ]]; then echo "$p (current)"; else echo "$p"; fi
    done
    exit 0
fi

name=$1
[[ $name != current && $name != */* && -d $dir/$name ]] || { echo "presets: no preset $name in $dir" >&2; exit 1; }
if [[ -e $dir/current && ! -L $dir/current ]]; then
    echo "presets: $dir/current is not a link; rename it, so the script can make its link there" >&2
    exit 1
fi
ln -sfn "$name" "$dir/current"
if pkill -USR1 -x glava; then
    echo "presets: $name, glava reloaded"
else
    echo "presets: $name (no glava running; it applies when glava starts)"
fi
