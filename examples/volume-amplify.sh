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

# glava reads this script's output: tail holds the same pipe and ends when its reader does, even with nothing to write
# (it follows this file, which does not grow: uutils' tail looks at its reader only for a regular file)
watch=
if [[ -p /dev/stdout ]]; then
    tail -n 0 -f "${BASH_SOURCE[0]}" &
    watch=$!
fi
events=
stop() {
    local p
    for p in "$watch" "$events"; do [[ -z $p ]] || kill "$p" 2>/dev/null || true; done
}
trap stop EXIT
glava_gone() { [[ -n $watch ]] && ! kill -0 "$watch" 2>/dev/null; }

emit() {
    local vol
    vol=$(LC_ALL=C pactl get-sink-volume @DEFAULT_SINK@ 2>/dev/null | grep -o '[0-9]*%' | head -n 1 | tr -d %) || true
    [[ -n $vol ]] || return 0
    (( vol < 5 )) && vol=5 # near silence: do not amplify the noise floor without limit
    printf 'amplify = %d\n' "$((base * 100 / vol))"
}

# at once, so the bars fit the volume from the start; then on each change (LC_ALL=C: pactl translates its events)
emit
exec {changes}< <(LC_ALL=C exec pactl subscribe 2>/dev/null)
events=$!
while ! glava_gone; do
    rc=0
    IFS= read -r -t 2 -u "$changes" line || rc=$?
    (( rc <= 128 )) || continue # nothing for 2 seconds
    (( rc == 0 )) || break      # pactl ended
    if [[ $line == *"on sink"* || $line == *"on server"* ]]; then emit; fi
done
