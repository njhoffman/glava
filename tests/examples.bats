#!/usr/bin/env bats
# The driver scripts in examples/, against fake mpc, pactl and pkill: their output is what glava --pipe reads

load helpers

setup() {
    glava_setup
    EX=$SRCDIR/examples
    mkdir -p "$SANDBOX/fake"
    export PATH=$SANDBOX/fake:$PATH
}
teardown() { glava_teardown; }

# fake NAME BODY: a command NAME on PATH running the bash BODY
fake() { printf '#!/usr/bin/env bash\n%s\n' "$2" > "$SANDBOX/fake/$1" && chmod +x "$SANDBOX/fake/$1"; }

@test "pywal-colors writes fg (color4) and bg (color0), and again when the colors change" {
    local colors=$SANDBOX/colors out=$SANDBOX/out _
    printf '#000011\n#111111\n#222222\n#333333\n#444444\n' > "$colors"
    WAL_COLORS=$colors WAL_POLL=0.1 timeout 10 "$EX/pywal-colors.sh" > "$out" 2>&1 3>&- &
    for _ in $(seq 50); do [[ $(wc -l < "$out") -ge 2 ]] && break; sleep 0.1; done
    # a different size: the script's stamp is mtime:size, and mtime may not move within the same second
    printf '#aa0000\n#111111\n#222222\n#333333\n#00bb00\n#555555\n' > "$colors"
    for _ in $(seq 50); do [[ $(wc -l < "$out") -ge 4 ]] && break; sleep 0.1; done
    kill %1 2>/dev/null || true
    run cat "$out"
    [ "$output" = $'fg = #444444\nbg = #000011\nfg = #00bb00\nbg = #aa0000' ] || { echo "$output"; return 1; }
}

@test "mpd-album-colors writes one color per album, the same each time it plays" {
    fake mpc 'case $1 in current) echo "${ALBUM:-Artist|Album}" ;; idle) exit 1 ;; esac'
    run "$EX/mpd-album-colors.sh"
    [ "$status" -eq 0 ] && [[ $output =~ ^fg\ =\ \#[0-9a-f]{6}$ ]] || { echo "$status: $output"; return 1; }
    local first=$output
    run "$EX/mpd-album-colors.sh"
    [ "$output" = "$first" ]
    ALBUM='Another|Record' run "$EX/mpd-album-colors.sh"
    [[ $output =~ ^fg\ =\ \#[0-9a-f]{6}$ && $output != "$first" ]] || { echo "$output"; return 1; }
}

@test "volume-amplify writes amplify at once and on each sink change, inversely to the volume" {
    fake pactl 'case $1 in
        get-sink-volume) echo "Volume: front-left: 32768 /  ${VOL:-50}% / -18.06 dB,   front-right: 32768 /  ${VOL:-50}% / -18.06 dB" ;;
        subscribe) echo "Event '\''change'\'' on sink #47"; echo "Event '\''new'\'' on client #9" ;;
    esac'
    run "$EX/volume-amplify.sh"
    [ "$output" = $'amplify = 600\namplify = 600' ] || { echo "$output"; return 1; }
    VOL=150 AMPLIFY=500 run "$EX/volume-amplify.sh"
    [ "${lines[0]}" = "amplify = 333" ]
    VOL=0 run "$EX/volume-amplify.sh" # floored at 5%
    [ "${lines[0]}" = "amplify = 6000" ]
}

@test "presets moves the current link, reloads glava, lists the presets and rejects others" {
    local dir=$SANDBOX/presets
    mkdir -p "$dir/plain" "$dir/radial-red"
    fake pkill 'echo "$*" >> "'"$SANDBOX"'/pkill.log"'
    GLAVA_PRESETS=$dir run "$EX/presets.sh" radial-red
    [ "$status" -eq 0 ] && [ "$(readlink "$dir/current")" = radial-red ] || { echo "$output"; return 1; }
    [ "$(cat "$SANDBOX/pkill.log")" = "-USR1 -x glava" ]
    GLAVA_PRESETS=$dir run "$EX/presets.sh"
    [ "$output" = $'plain\nradial-red (current)' ] || { echo "$output"; return 1; }
    for bad in current ../x nosuch; do
        GLAVA_PRESETS=$dir run "$EX/presets.sh" "$bad"
        [ "$status" -eq 1 ] || { echo "$bad: $status $output"; return 1; }
    done
    [ "$(readlink "$dir/current")" = radial-red ]
}

# gallery tests: a fake glava that records its arguments and standard input, reads 4096 bytes from its -s FIFO when
# it has one, and stays up (or exits 1 at once for -m broken)
# Whether PID still runs: a zombie does not. A gallery window outlives the script that started it, so a closed one
# waits for PID 1 to reap it, and in a container whose PID 1 never does (GitHub's `tail -f /dev/null`) it stays a zombie.
running() {
    [ -r "/proc/$1/stat" ] || return 1
    local stat
    stat=$(<"/proc/$1/stat")
    stat=${stat##*) }
    [ "${stat%% *}" != Z ]
}

gallery_setup() {
    export GALLERY_STATE=$SANDBOX/gallery GALLERY_START_WAIT=0.3 NO_COLOR=1
    mkdir -p "$GALLERY_STATE"
    fake glava-fake 'log='"$SANDBOX"'/glava.log
src=""; prev=""
for a in "$@"; do [[ $prev == -s ]] && src=$a; [[ $a == broken ]] && { echo "Error: no module broken" >&2; exit 1; }; prev=$a; done
printf "%s\n" "$*" >> "$log"
cat > "'"$SANDBOX"'/stdin.$$"
[[ -n $src ]] && head -c 4096 "$src" | wc -c > "'"$SANDBOX"'/audio.$$"
exec sleep 30'
    export GLAVA_GALLERY_RUN=$SANDBOX/fake/glava-fake
}

@test "gallery lists every preset with a title and what it shows, the installed bars first" {
    run "$EX/gallery.sh" --list
    [ "$status" -eq 0 ] && [[ ${lines[0]} == $'bars\tBars, as installed' ]] || { echo "$output"; return 1; }
    local n f
    n=$(ls "$SRCDIR"/presets/*.preset "$SRCDIR"/presets/*/preset | wc -l)
    [ "${#lines[@]}" -eq "$n" ] || { echo "$n files: $output"; return 1; }
    for f in "$SRCDIR"/presets/*.preset "$SRCDIR"/presets/*/preset; do
        grep -q '^# title: .' "$f" && grep -q '^# shows: .' "$f" || { echo "$f lacks # title: or # shows:"; return 1; }
    done
}

@test "gallery reads a preset's arguments: a short option splits from its value, a long one stays whole" {
    run bash -c '"$1" --args bars-heavy | tr "\0" "|"' _ "$EX/gallery.sh"
    [ "$output" = "-m|bars|-r|setgravitystep 1.2|-r|setavgframes 10|-r|setsmoothfactor 0.08|" ] || { echo "$output"; return 1; }
    run bash -c '"$1" --args bars-piped | tr "\0" "|"' _ "$EX/gallery.sh"
    [ "$output" = "-m|bars|--pipe=fg|--pipe=bg|" ] || { echo "$output"; return 1; }
    run "$EX/gallery.sh" --args ../bars
    [ "$status" -ne 0 ] && [[ $output == *"no preset ../bars"* ]]
}

@test "gallery previews the settings against the installed defaults, its own files and its pipe input" {
    NO_COLOR=1 run "$EX/gallery.sh" --preview bars-spectrum
    [[ ${lines[0]} == "Bars colored by frequency" ]] || { echo "$output"; return 1; }
    [[ $output == *$'- #define COLOR_MODE HEIGHT\n+ #define COLOR_MODE SPECTRUM'* ]] || { echo "$output"; return 1; }
    [[ $output == *"  #request mod bars (the default)"* ]] || { echo "$output"; return 1; }
    [[ $output == *"glava -m bars -D COLOR_MODE=SPECTRUM -D 'PALETTE=#ff3030, "* ]] || { echo "$output"; return 1; }
    NO_COLOR=1 run "$EX/gallery.sh" --preview bars-heavy
    [[ $output == *$'- #request setgravitystep 4.2\n+ #request setgravitystep 1.2'* ]] || { echo "$output"; return 1; }
    NO_COLOR=1 run "$EX/gallery.sh" --preview two-pass-glow
    [[ $output == *$'+ #request mod glow'* && $output == *$'  glow/1.frag\n  glow/2.frag'* ]] || { echo "$output"; return 1; }
    NO_COLOR=1 run "$EX/gallery.sh" --preview bars-piped
    [[ $output == *$'Written to its standard input:\n  fg = #ff4f8b\n  bg = #ffd0e0'* ]] || { echo "$output"; return 1; }
}

@test "gallery runs a preset in its own config directory, replaces the last window or adds one, closes them all" {
    gallery_setup
    GLAVA=$GLAVA_GALLERY_RUN "$EX/gallery.sh" --run replace bars-piped 3>&-
    GLAVA=$GLAVA_GALLERY_RUN "$EX/gallery.sh" --run add two-pass-glow 3>&-
    GLAVA=$GLAVA_GALLERY_RUN "$EX/gallery.sh" --run replace wave 3>&-
    [ "$(ls -d "$GALLERY_STATE"/w* | wc -l)" -eq 2 ] || { ls "$GALLERY_STATE"; return 1; }
    local first second
    first=$(cat "$GALLERY_STATE/w0/pid") second=$(cat "$GALLERY_STATE/w1/pid")
    running "$first" && running "$second"
    run cat "$SANDBOX/glava.log"
    [[ ${lines[0]} == "--config-dir $GALLERY_STATE/w0/config -r setgeometry 40 60 640 360 -r settitle \"GLava gallery: bars-piped\" -r setfocused false -m bars --pipe=fg --pipe=bg" ]] \
        || { echo "$output"; return 1; }
    [[ ${lines[1]} == *"/w1/config "*"two-pass-glow"*"-m glow" && ${lines[2]} == *"/w1/config "*"wave"*"-m wave"* ]] \
        || { echo "$output"; return 1; }
    [ "$(cat "$SANDBOX"/stdin.* | sort | tr '\n' '|')" = "bg = #ffd0e0|fg = #ff4f8b|" ] || { cat "$SANDBOX"/stdin.*; return 1; }
    [ -f "$GALLERY_STATE/w1/config/glow/2.frag" ] && [ ! -e "$GALLERY_STATE/w1/config/preset" ]
    "$EX/gallery.sh" --close-all
    [ -z "$(ls -d "$GALLERY_STATE"/w* 2>/dev/null)" ]
    local _
    for _ in $(seq 20); do running "$first" || running "$second" || break; sleep 0.1; done
    ! running "$first" && ! running "$second"
}

@test "gallery's enter: runs a preset, turns it off when it is running, runs it again when it was closed by hand" {
    gallery_setup
    local GLAVA=$GLAVA_GALLERY_RUN pid _
    export GLAVA
    "$EX/gallery.sh" --toggle bars 3>&-
    pid=$(cat "$GALLERY_STATE/w0/pid")
    running "$pid"
    run "$EX/gallery.sh" --preview bars
    [[ $output == *"Running: enter turns it off"* ]] || { echo "$output"; return 1; }
    "$EX/gallery.sh" --toggle bars 3>&-
    [ -z "$(ls -d "$GALLERY_STATE"/w* 2>/dev/null)" ] && [ ! -e "$GALLERY_STATE/last" ]
    for _ in $(seq 20); do running "$pid" || break; sleep 0.1; done
    ! running "$pid"
    run "$EX/gallery.sh" --preview bars
    [[ $output != *"Running:"* ]] || { echo "$output"; return 1; }
    # another preset replaces it; a second window of its own is turned off with the first, the others stay
    "$EX/gallery.sh" --toggle bars 3>&-
    "$EX/gallery.sh" --run add wave 3>&-
    "$EX/gallery.sh" --run add bars 3>&-
    "$EX/gallery.sh" --toggle bars 3>&-
    [ "$(cat "$GALLERY_STATE"/w*/name)" = wave ] || { cat "$GALLERY_STATE"/w*/name; return 1; }
    "$EX/gallery.sh" --toggle graph 3>&-
    [ "$(cat "$GALLERY_STATE"/w*/name | sort | tr '\n' ' ')" = "graph wave " ] || { cat "$GALLERY_STATE"/w*/name; return 1; }
    "$EX/gallery.sh" --toggle halo 3>&-
    [ "$(cat "$GALLERY_STATE"/w*/name | sort | tr '\n' ' ')" = "halo wave " ] || { cat "$GALLERY_STATE"/w*/name; return 1; }
    # its window closed by hand: enter runs it again
    pid=$(cat "$GALLERY_STATE/w$(cat "$GALLERY_STATE/last")/pid")
    kill "$pid"
    for _ in $(seq 20); do running "$pid" || break; sleep 0.1; done
    "$EX/gallery.sh" --toggle halo 3>&-
    [ "$(cat "$GALLERY_STATE/w$(cat "$GALLERY_STATE/last")/pid")" != "$pid" ]
    [ "$(cat "$GALLERY_STATE"/w*/name | sort | tr '\n' ' ')" = "halo wave " ] || { cat "$GALLERY_STATE"/w*/name; return 1; }
    run "$EX/gallery.sh" --toggle nosuch
    [ "$status" -ne 0 ]
    "$EX/gallery.sh" --close-all
}

@test "the gallery has every module as installed, and a preset for each main setting" {
    local m mode args
    for m in "$SRCDIR"/shaders/glava/*/1.frag; do
        m=$(basename "$(dirname "$m")")
        [[ $m == test || $m == util ]] && continue
        args=$("$EX/gallery.sh" --args "$m" | tr '\0' ' ') || { echo "no preset $m"; return 1; }
        [[ $args =~ ^-m\ $m\ (-r\ setgeometry\ [0-9\ ]*)?$ ]] || { echo "$m is not as installed: $args"; return 1; }
    done
    for mode in SPECTRUM LEVEL CYCLE HUE DRIFT; do
        grep -q "^-D COLOR_MODE=$mode$" "$SRCDIR"/presets/*.preset || { echo "no preset: COLOR_MODE $mode"; return 1; }
    done
    local s
    for s in "bars DIRECTION" "bars FLIP" "bars MIRROR_YX" "bars BLOOM" "bars BEAT_FLASH" "circle C_FILL" "circle BASS_PULSE" \
             "graph DIRECTION" "graph INVERT" "graph MIRROR_YX" "graph JOIN_CHANNELS" "graph DRAW_OUTLINE" \
             "radial NBARS" "radial BASS_PULSE" "radial CENTER_OFFSET_Y" "wave CHANNEL" "wave MIRROR_YX" "wave BLOOM" \
             "halo RING_AMPLIFY" "halo CENTER" "radial CENTER" "radial PARTICLES" "radial SMOKE" "circle CENTER" \
             "radial BEAT_RING" "bars BASS_SWELL" "halo RISE" "halo PARTICLE_SHAPE" "halo SMOKE" "vu STYLE" "vu LAYOUT" "vu PEAK_NEEDLE" "vu FACE"; do
        grep -lx -- "-m ${s% *}" "$SRCDIR"/presets/*.preset | xargs grep -q "^-D ${s#* }=" || { echo "no preset: $s"; return 1; }
    done
}

@test "gallery's generated signal feeds a window's FIFO; a preset that fails is reported and leaves nothing running" {
    command -v python3 > /dev/null || skip "needs python3"
    gallery_setup
    run "$EX/gallery.sh" --toggle-audio
    [[ $output == *"audio (generated signal)"* ]] || { echo "$output"; return 1; }
    GLAVA=$GLAVA_GALLERY_RUN "$EX/gallery.sh" --run add bars 3>&-
    local _
    for _ in $(seq 50); do [ -s "$SANDBOX"/audio.* ] 2>/dev/null && break; sleep 0.1; done
    [ "$(cat "$SANDBOX"/audio.*)" = 4096 ] || { ls "$SANDBOX"; return 1; }
    grep -q -- "-a fifo -s $GALLERY_STATE/w0/audio.fifo" "$SANDBOX/glava.log"
    # broken: glava never opens the FIFO, so the generator waits in open() until the gallery stops it
    mkdir -p "$SANDBOX/presets"
    printf '# title: Broken\n# shows: nothing\n-m broken\n' > "$SANDBOX/presets/broken.preset"
    GLAVA_GALLERY_DIR=$SANDBOX/presets GLAVA=$GLAVA_GALLERY_RUN "$EX/gallery.sh" --run add broken 3>&-
    [ ! -d "$GALLERY_STATE/w1" ] && grep -q "no module broken" "$GALLERY_STATE/failed.broken"
    GLAVA_GALLERY_DIR=$SANDBOX/presets run "$EX/gallery.sh" --preview broken
    [[ $output == *$'The last run failed:\nError: no module broken'* ]] || { echo "$output"; return 1; }
    "$EX/gallery.sh" --close-all
    sleep 0.3
    ! pgrep -f "$GALLERY_STATE/w" > /dev/null || { pgrep -fa "$GALLERY_STATE/w"; return 1; }
    run "$EX/gallery.sh" --toggle-audio
    [[ $output == *"audio (default)"* ]]
}
