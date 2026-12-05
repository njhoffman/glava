#!/usr/bin/env bash
# Keep the bars the same height when the volume changes: raises a module's amplification as the default
# sink's volume goes down, and lowers it as the volume goes up.
#
#   examples/volume-amplify.sh | glava -m bars --pipe=amplify:float
#
# AMPLIFY is the amplification at 100% volume (default 300, the bars module's own; radial 300, circle 150,
# wave 500); the modules scale it by the window height like their default. Needs pactl (PulseAudio, or
# PipeWire's pulse server). The script ends when glava does.
set -euo pipefail
command -v pactl >/dev/null || { echo "volume-amplify: needs pactl" >&2; exit 1; }

base=${AMPLIFY:-300}

emit() {
    local vol
    vol=$(pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null | grep -o '[0-9]*%' | head -n 1 | tr -d %) || true
    [[ -n $vol ]] || return 0
    (( vol < 5 )) && vol=5 # near silence: do not amplify the noise floor without limit
    printf 'amplify = %d\n' "$((base * 100 / vol))"
}

# at once: a piped binding reads 0 until its first value
emit
pactl subscribe 2>/dev/null | while read -r line; do
    [[ $line == *"on sink"* || $line == *"on server"* ]] && emit
done
