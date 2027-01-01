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

@test "pywal-colors and volume-amplify end when glava does, with nothing new to write" {
    printf '#000011\n#111111\n#222222\n#333333\n#444444\n' > "$SANDBOX/colors"
    fake pactl 'case $1 in get-sink-volume) echo "Volume: front-left: 32768 /  50% / -18.06 dB" ;;
        subscribe) echo $$ > "'"$SANDBOX"'/pactl.pid"; exec sleep 60 ;; esac'
    local s rc
    for s in pywal-colors volume-amplify; do
        # head is glava: it takes the first line and goes, once volume-amplify's pactl has started (it is looked for below)
        rc=0
        WAL_COLORS=$SANDBOX/colors WAL_POLL=0.2 timeout 15 bash -c '"$1" | {
            head -n 1 > "$2"
            [[ $1 != *volume-amplify* ]] || for _ in {1..100}; do [[ ! -s $3 ]] || break; sleep 0.1; done
        }' _ "$EX/$s.sh" "$SANDBOX/out" "$SANDBOX/pactl.pid" 3>&- || rc=$?
        [ "$rc" -eq 0 ] || { echo "$s: $rc (124: it was still running)"; return 1; }
        [ -s "$SANDBOX/out" ] || { echo "$s wrote nothing"; return 1; }
    done
    # gone, or a zombie: a container's PID 1 may never collect it (GitHub's is tail), and kill -0 finds those too
    local pid _
    pid=$(cat "$SANDBOX/pactl.pid")
    for _ in $(seq 20); do [[ $(ps -o stat= -p "$pid") == [!Z]* ]] || return 0; sleep 0.1; done
    echo "pactl was left running: $(ps -o pid=,stat=,args= -p "$pid")"
    return 1
}

@test "presets refuses a real directory named current" {
    mkdir -p "$SANDBOX/presets/plain" "$SANDBOX/presets/current"
    fake pkill 'exit 0'
    GLAVA_PRESETS=$SANDBOX/presets run "$EX/presets.sh" plain
    [ "$status" -eq 1 ]
    [[ $output == *"is not a link"* ]] || { echo "$output"; return 1; }
    [ -z "$(ls -A "$SANDBOX/presets/current")" ]
}

@test "mpd-album-colors writes one color per album, the same each time it plays" {
    # as mpc: a bare | in the format is "or", so only what stands before it is printed
    fake mpc 'a=${ALBUM:-Artist|Album}; case $1 in current) if [[ $3 == *"%#|%"* ]]; then echo "$a"; else echo "${a%%|*}"; fi ;; idle) exit 1 ;; esac'
    run "$EX/mpd-album-colors.sh"
    [ "$status" -eq 0 ] && [[ $output =~ ^fg\ =\ \#[0-9a-f]{6}$ ]] || { echo "$status: $output"; return 1; }
    local first=$output
    run "$EX/mpd-album-colors.sh"
    [ "$output" = "$first" ]
    ALBUM='Another|Record' run "$EX/mpd-album-colors.sh"
    [[ $output =~ ^fg\ =\ \#[0-9a-f]{6}$ && $output != "$first" ]] || { echo "$output"; return 1; }
    # another album of the same artist has its own color
    ALBUM='Artist|Second' run "$EX/mpd-album-colors.sh"
    [[ $output =~ ^fg\ =\ \#[0-9a-f]{6}$ && $output != "$first" ]] || { echo "same artist: $output"; return 1; }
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
    # no outputs of this machine's: what plays there would be a source to step through
    mkdir -p "$SANDBOX/nosound"
    printf '#!/bin/sh\nexit 1\n' > "$SANDBOX/nosound/pactl"
    chmod +x "$SANDBOX/nosound/pactl"
    PATH=$SANDBOX/nosound:$PATH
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
    [ "$status" -ne 0 ]
    [[ $output == *"no preset ../bars"* ]]
}

@test "gallery previews the settings against the installed defaults, its own files and its pipe input" {
    NO_COLOR=1 run "$EX/gallery.sh" --preview bars-spectrum
    [[ ${lines[2]} == "Bars colored by frequency   bars-spectrum" ]] || { echo "$output"; return 1; }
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
    # its own module goes along, the preset file does not
    [ -f "$GALLERY_STATE/w1/config/glow/2.frag" ]
    [ ! -e "$GALLERY_STATE/w1/config/preset" ]
    GLAVA=$GLAVA_GALLERY_RUN "$EX/gallery.sh" --run replace wave 3>&-
    [ "$(ls -d "$GALLERY_STATE"/w* | wc -l)" -eq 2 ] || { ls "$GALLERY_STATE"; return 1; }
    local first second
    first=$(cat "$GALLERY_STATE/w0/pid") second=$(cat "$GALLERY_STATE/w1/pid")
    running "$first"
    running "$second"
    run cat "$SANDBOX/glava.log"
    [[ ${lines[0]} == "--config-dir $GALLERY_STATE/w0/config -r setgeometry 40 60 640 360 -r settitle \"GLava gallery: bars-piped\" -r setfocused false --status-fd=9 -m bars --pipe=fg --pipe=bg" ]] \
        || { echo "$output"; return 1; }
    [[ ${lines[1]} == *"/w1/config "*"two-pass-glow"*"-m glow" && ${lines[2]} == *"/w1/config "*"wave"*"-m wave"* ]] \
        || { echo "$output"; return 1; }
    [ "$(cat "$SANDBOX"/stdin.* | sort | tr '\n' '|')" = "bg = #ffd0e0|fg = #ff4f8b|" ] || { cat "$SANDBOX"/stdin.*; return 1; }
    "$EX/gallery.sh" --close-all
    [ -z "$(ls -d "$GALLERY_STATE"/w* 2>/dev/null)" ]
    local _
    for _ in $(seq 20); do running "$first" || running "$second" || break; sleep 0.1; done
    ! running "$first" || return 1
    ! running "$second" || return 1
}

@test "gallery's enter: runs a preset, turns it off when it is running, runs it again when it was closed by hand" {
    gallery_setup
    local GLAVA=$GLAVA_GALLERY_RUN pid _
    export GLAVA
    "$EX/gallery.sh" --toggle bars 3>&-
    pid=$(cat "$GALLERY_STATE/w0/pid")
    running "$pid"
    run "$EX/gallery.sh" --preview bars
    [[ ${lines[0]} == *"● running" ]] || { echo "$output"; return 1; }
    "$EX/gallery.sh" --toggle bars 3>&-
    [ -z "$(ls -d "$GALLERY_STATE"/w* 2>/dev/null)" ]
    [ ! -e "$GALLERY_STATE/last" ]
    for _ in $(seq 20); do running "$pid" || break; sleep 0.1; done
    ! running "$pid" || return 1
    run "$EX/gallery.sh" --preview bars
    [[ ${lines[0]} == *"○ not running" ]] || { echo "$output"; return 1; }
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
    for mode in SPECTRUM LEVEL CYCLE HUE DRIFT FLOW PULSE CHANNELS; do
        grep -q "^-D COLOR_MODE=$mode$" "$SRCDIR"/presets/*.preset "$SRCDIR"/styles/*.style || { echo "no preset: COLOR_MODE $mode"; return 1; }
    done
    local s
    for s in "bars DIRECTION" "bars FLIP" "bars MIRROR_YX" "bars BLOOM" "bars BEAT_FLASH" "circle C_FILL" "circle BASS_PULSE" \
             "graph DIRECTION" "graph INVERT" "graph MIRROR_YX" "graph JOIN_CHANNELS" "graph DRAW_OUTLINE" \
             "radial NBARS" "radial BASS_PULSE" "radial CENTER_OFFSET_Y" "wave CHANNEL" "wave MIRROR_YX" "wave BLOOM" \
             "halo RING_AMPLIFY" "halo CENTER" "radial CENTER" "radial PARTICLES" "radial SMOKE" "circle CENTER" \
             "radial BEAT_RING" "bars BASS_SWELL" "halo RISE" "halo PARTICLE_SHAPE" "halo SMOKE" "vu STYLE" "vu LAYOUT" "vu PEAK_NEEDLE" "vu FACE" \
             "waterfall MIRROR_YX" "waterfall FLIP" "waterfall FADE" "waterfall GAIN" \
             "bars SAMPLE_HIGH_HZ" "graph ANTI_ALIAS" "graph DRAW_HIGHLIGHT" "graph VSCALE" "wave BRIGHTEN" "circle CENTER_COLOR" \
             "circle AMPLIFY" "radial C_RADIUS" "radial SMOKE_COLOR" "halo PARTICLE_LIFE" "halo SPREAD" \
             "halo FIT" "halo CENTER_OFFSET_X" "vu LED_FLOOR" "vu FLIP" "vu PEAK_COLOR"; do
        grep -lx -- "-m ${s% *}" "$SRCDIR"/presets/*.preset | xargs grep -q "^-D ${s#* }=" || { echo "no preset: $s"; return 1; }
    done
    for s in prev last cursor; do # the sources of a module's own
        grep -rq "^#request uniform \"$s\"" "$SRCDIR"/presets/*/ || { echo "no preset's module reads $s"; return 1; }
    done
}

@test "every color style has a title, a kind, a mode and a palette, and sets only what every module has" {
    local f n=0 d m
    for f in "$SRCDIR"/styles/*.style; do
        n=$((n + 1))
        grep -q '^# title: .' "$f" && grep -qE '^# kind: (static|dynamic)$' "$f" && grep -q '^-D COLOR_MODE=[A-Z]*$' "$f" \
            && grep -qE '^-D PALETTE=#[0-9a-f]{6}(, #[0-9a-f]{6}){0,7}$' "$f" || { echo "$f"; cat "$f"; return 1; }
        ! grep -vE '^(# (title|kind): |-D [A-Z_]+=)' "$f" || { echo "$f: a line of another kind"; return 1; }
        while read -r d; do
            for m in bars graph wave radial circle halo vu waterfall; do
                grep -q "^#define $d " "$SRCDIR/shaders/glava/$m.glsl" || { echo "$f: $m has no $d"; return 1; }
            done
        done < <(sed -n 's/^-D \([A-Z_]*\)=.*/\1/p' "$f")
    done
    (( n >= 20 ))
}

@test "gallery styles: they take the place of the preset's own colors, step round, and run in the window; the list counts them" {
    gallery_setup
    local data=$EX/gallery_data.py
    run bash -c '"$1" args bars-spectrum fire | tr "\0" "|"' _ "$data"
    [ "$output" = "-m|bars|-D|COLOR_MODE=HEIGHT|-D|PALETTE=#ff3010, #ff9020, #ffe070|" ] || { echo "$output"; return 1; }
    run "$data" args bars-glsl fire
    [ "$status" -ne 0 ]
    [[ $output == *"bars-glsl has no style fire"* ]]
    local n first
    n=$("$data" styles bars | wc -l)
    [ "$n" -eq $(( $(ls "$SRCDIR"/styles/*.style | wc -l) + 1 )) ]
    first=$("$data" styles bars | sed -n '2s/\t.*//p')
    run "$EX/gallery.sh" --rows
    [[ ${lines[0]} =~ ^bars$'\t'"  bars "\ +"bars "\ +"Bars, as installed"$ ]] || { echo "$output"; return 1; }
    run "$EX/gallery.sh" --preview bars
    [[ ${lines[1]} == "not rated   style 1/$n: its own colors" ]] || { echo "$output"; return 1; }
    local GLAVA=$GLAVA_GALLERY_RUN
    export GLAVA
    "$EX/gallery.sh" --style bars +1 # not running: nothing starts
    [ ! -e "$SANDBOX/glava.log" ]
    [ "$("$data" style bars)" = "$first" ]
    "$EX/gallery.sh" --toggle bars 3>&-
    grep -q "GLava gallery: bars ($first)" "$SANDBOX/glava.log"
    "$EX/gallery.sh" --run add wave 3>&-
    "$EX/gallery.sh" --style bars -1 3>&- # in its own window, not the one opened last
    [ "$(cat "$GALLERY_STATE/w0/name") $(cat "$GALLERY_STATE/w1/name")" = "bars wave" ]
    [[ $(tail -n 1 "$SANDBOX/glava.log") == *'"GLava gallery: bars" '*"-m bars" ]] || { cat "$SANDBOX/glava.log"; return 1; }
    "$EX/gallery.sh" --style bars -1 3>&- # round from the first to the last
    [ "$("$data" style bars)" = "$("$data" styles bars | tail -n 1 | cut -f 1)" ]
    "$EX/gallery.sh" --close-all
    # a preset, a style and a preset's own list of styles, in the user's directory
    mkdir -p "$XDG_CONFIG_HOME/glava/gallery/presets" "$XDG_CONFIG_HOME/glava/gallery/styles"
    printf '# title: Mine\n# shows: x\n# styles: plum fire\n-m wave\n' > "$XDG_CONFIG_HOME/glava/gallery/presets/mine.preset"
    printf '# title: Plum\n# kind: static\n-D PALETTE=#702060\n' > "$XDG_CONFIG_HOME/glava/gallery/styles/plum.style"
    run "$data" styles mine
    [ "$(cut -f 1 <<< "$output" | tr '\n' ' ')" = "own fire plum " ] || { echo "$output"; return 1; }
    run "$EX/gallery.sh" --preview mine
    [[ ${lines[0]} == wave*"○ not running" && ${lines[1]} == "not rated   style 1/3: its own colors" && ${lines[2]} == "Mine   mine" ]] || { echo "$output"; return 1; }
}

@test "gallery ratings: kept in a file, the best style first, 0 hides a style or the preset, reported and pruned" {
    gallery_setup
    local data=$EX/gallery_data.py file=$XDG_CONFIG_HOME/glava/gallery/ratings.tsv
    run "$data" report
    [[ $output == "No ratings yet"* ]]
    "$EX/gallery.sh" --rate wave 2
    "$data" rate wave fire 3
    "$data" rate wave ice 0
    "$data" rate wave nosuch 3 && return 1
    "$data" rate wave fire 4 && return 1
    [ "$(cut -f 1-3 "$file" | tr '\t\n' ' |')" = "wave fire 3|wave ice 0|wave own 2|" ] || { cat "$file"; return 1; }
    [ "$("$data" style wave)" = fire ]
    ! "$data" styles wave | grep -q '^ice' || return 1
    run "$EX/gallery.sh" --rows
    grep -q $'^wave\t.* ★★★  Fire  ' <<< "$output" || { echo "$output"; return 1; }
    run "$EX/gallery.sh" --report
    [[ $output == *"3 ratings, 1.7 on average"* && $output == *"wave, Fire"* ]] || { echo "$output"; return 1; }
    # the whole preset, hidden, shown on request, pruned and brought back
    mkdir -p "$SANDBOX/presets"
    cp "$SRCDIR"/presets/{bars,wave}.preset "$SANDBOX/presets/"
    export GLAVA_GALLERY_DIR=$SANDBOX/presets
    "$EX/gallery.sh" --rate bars 0
    run "$EX/gallery.sh" --rows
    [[ $output != *$'bars\t'* && $output == *$'wave\t'* ]] || { echo "$output"; return 1; }
    "$EX/gallery.sh" --toggle-hidden
    run "$EX/gallery.sh" --rows
    [[ $output =~ bars$'\t'"  bars "\ +"bars  x  " ]] || { echo "$output"; return 1; }
    run "$data" prune
    [[ $output == *"bars.preset: rated 0" && -f $SANDBOX/presets/bars.preset ]]
    "$EX/gallery.sh" --rate bars -
    run "$data" prune --yes
    [ -z "$output" ]
    "$data" rate bars own 0
    "$data" prune --yes
    [ ! -e "$SANDBOX/presets/bars.preset" ]
    [ -e "$SANDBOX/presets/wave.preset" ]
}

@test "gallery's generated signal feeds a window's FIFO; a preset that fails is reported and leaves nothing running" {
    command -v python3 > /dev/null || skip "needs python3"
    gallery_setup
    run "$EX/gallery.sh" --toggle-audio
    [[ $output == *"audio: generated signal"* ]] || { echo "$output"; return 1; }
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
    [[ $output == *"audio: auto, "* || $output == *"audio: default output"* ]] || { echo "$output"; return 1; }
}
