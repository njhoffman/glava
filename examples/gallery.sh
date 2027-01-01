#!/usr/bin/env bash
# Browse GLava's example presets: an fzf list whose preview shows what each preset demonstrates and the settings
# that make it, against the installed defaults. Each preset runs in its own GLava window with a configuration
# directory of its own, so ~/.config/glava is never read or changed.
#
#   examples/gallery.sh                    (installed as glava-gallery, see its --help)
#   examples/gallery.sh --demo [PRESET]    demo mode without the list
#
#   enter       run the preset, replacing the window opened last; on a preset that is running, turn it off
#   alt-enter   run it in another window, beside the others
#   shift-left, shift-right    the previous or next color style (on a running preset, in its window too)
#   alt-1, alt-2, alt-3        rate the preset in its current style; alt-0 hides it, and has it removed when presets
#                              are next built (in its own colors: the whole preset, else just that style of it);
#                              alt-backspace takes the rating back
#   ctrl-d      demo mode: the presets one after another from this one, 20 seconds each, with the preset's name over
#               the window; keys work in the window (? lists them), and the list follows. ctrl-d again, or enter
#               on a preset, leaves it
#   alt-e       edit the preset in rofi menus (alt-n: a new one); a change shows at once where it runs
#   alt-s       save its edits, over it or under a new name; alt-u drops them
#   alt-h       show the hidden presets too (alt-backspace brings one back), or hide them again
#   alt-r       what the ratings say: the modules, styles and settings liked best, and pairs to try next
#   ctrl-x      close every window the gallery opened (quitting closes them too)
#   ctrl-s      switch the audio of windows opened next: the default output, or a generated signal (tones
#               sweeping across the spectrum over a beat) for a machine that plays nothing
#
# A preset is presets/NAME.preset, or presets/NAME/preset next to the module directories it needs: `# title:` and
# `# shows:` lines, `# pipe: LINE` lines written to glava's standard input (for --pipe), other `#` lines as
# description, then glava's arguments, one per line: a short option and its value (`-D NAME=VALUE`,
# `-r REQUEST ARGS`, `-m MODULE`) or a long option with `=` (`--pipe=fg`).
#
# A color style is styles/NAME.style: `-D` lines that take the place of the preset's. Your own presets and styles, and
# the ratings, are in ~/.config/glava/gallery (GLAVA_GALLERY_CONFIG); see gallery_data.py, which reads them all.
#
# GLAVA (glava) is the binary to run, GLAVA_GALLERY_DIR the presets directory, GLAVA_SHADERS the installed shaders
# the preview compares with. Needs fzf and python3.
set -euo pipefail

self=$(realpath "$0")
here=$(dirname "$self")
glava_bin=${GLAVA:-glava}

presets_dir() {
    local d
    for d in "${GLAVA_GALLERY_DIR:-}" "$here/../presets" "${XDG_DATA_HOME:-$HOME/.local/share}/glava/presets" \
             /usr/local/share/glava/presets /usr/share/glava/presets; do
        [[ -n $d && -d $d ]] && { realpath "$d"; return; }
    done
    echo "gallery: no presets directory (set GLAVA_GALLERY_DIR)" >&2
    exit 1
}

shaders_dir() {
    local d
    local IFS=:
    for d in "${GLAVA_SHADERS:-}" "$here/../shaders/glava" "$HOME/.local/etc/xdg/glava" \
             $(for x in ${XDG_CONFIG_DIRS:-/etc/xdg}; do echo "$x/glava"; done); do
        [[ -n $d && -f $d/rc.glsl ]] && { echo "$d"; return; }
    done
    return 0 # none found: empty, which the callers check (set -e would end the script at the assignment)
}

# preset_file NAME: the preset's file
preset_file() { data file "$1"; }

# header FILE KEY: the text of `# KEY:` lines
header() { sed -n "s/^# $2: *//p" "$1"; }

data() { python3 "$here/gallery_data.py" "$@"; }

# current_style NAME: the color style the preset has now
current_style() { data style "$1"; }

# preset_args NAME: glava's arguments, each ended by a NUL
preset_args() {
    local line
    while IFS= read -r line || [[ -n $line ]]; do
        [[ -z $line || $line == \#* ]] && continue
        if [[ $line == -[!-]\ * ]]; then
            printf '%s\0%s\0' "${line%% *}" "${line#* }"
        else
            printf '%s\0' "$line"
        fi
    done < "$(preset_file "$1")"
}

list() {
    local dir f name
    dir=$(presets_dir)
    for f in "$dir"/*.preset "$dir"/*/preset; do
        [[ -f $f ]] || continue
        if [[ ${f##*/} == preset ]]; then name=${f%/preset}; else name=${f%.preset}; fi
        name=${name##*/}
        printf '%s\t%s\n' "$name" "$(header "$f" title)"
    done | LC_ALL=C sort -t $'\t' -k 1,1
}

# shell_words ARGS...: the arguments as a command line would take them, quoted only where needed
shell_words() {
    local a out=()
    for a in "$@"; do
        if [[ $a =~ ^[A-Za-z0-9_=./:#,@+-]+$ ]]; then out+=("$a"); else out+=("'${a//\'/\'\\\'\'}'"); fi
    done
    printf '%s' "${out[*]}"
}

if [[ -z ${NO_COLOR:-} ]]; then
    bold=$'\e[1m' red=$'\e[31m' green=$'\e[32m' dim=$'\e[2m' off=$'\e[0m'
else
    bold='' red='' green='' dim='' off=''
fi

preview() {
    local f shaders module=bars own='' args=() i a old
    f=$(preset_file "$1")
    shaders=$(shaders_dir)
    [[ ${f##*/} == preset ]] && own=$(dirname "$f")
    local style styles rating
    style=$(current_style "$1")
    mapfile -d '' args < <(data args "$1" "$style")
    for (( i = 0; i < ${#args[@]}; ++i )); do
        [[ ${args[i]} == -m ]] && module=${args[i + 1]:-bars}
    done
    printf '%s%s%s\n' "$bold" "$(header "$f" title)" "$off"
    styles=$(data styles "$1")
    rating=$(awk -F '\t' -v s="$style" '$1 == s { print $4 }' <<< "$styles")
    printf 'Style %s: %s' "$(awk -F '\t' -v s="$style" '$1 == s { n = NR } END { print n "/" NR }' <<< "$styles")" \
        "$(awk -F '\t' -v s="$style" '$1 == s { print $2 ($3 == "dynamic" ? ", moving" : "") }' <<< "$styles")"
    case $rating in
        '') printf ', not rated\n\n' ;;
        0)  printf ', rated 0 (hidden)\n\n' ;;
        *)  printf ', rated %s\n\n' "$rating" ;;
    esac
    header "$f" shows
    sed -n '/^# \(title\|shows\|pipe\|styles\):/d; s/^# \{0,1\}//p' "$f"
    printf '\n%sSettings, against the installed defaults:%s\n' "$bold" "$off"
    for (( i = 0; i < ${#args[@]}; ++i )); do
        a=${args[i]}
        case $a in
            -m)
                old=''
                [[ -n $shaders ]] && old=$(sed -n 's/^#request mod //p' "$shaders/rc.glsl" | head -n 1)
                if [[ $old == "${args[i + 1]}" ]]; then
                    printf '  #request mod %s (the default)\n' "$old"
                else
                    [[ -n $old ]] && printf '%s- #request mod %s%s\n' "$red" "$old" "$off"
                    printf '%s+ #request mod %s%s\n' "$green" "${args[i + 1]}" "$off"
                fi
                ((++i)) ;;
            -D)
                local name=${args[i + 1]%%=*} value=${args[i + 1]#*=}
                ((++i))
                old=''
                [[ -n $shaders && -f $shaders/$module.glsl ]] \
                    && old=$(grep -m 1 -E "^#define $name( |$)" "$shaders/$module.glsl" || true)
                [[ -n $old ]] && printf '%s- %s%s\n' "$red" "$old" "$off"
                printf '%s+ #define %s %s%s\n' "$green" "$name" "$value" "$off" ;;
            -r)
                local req=${args[i + 1]%% *}
                old=''
                [[ -n $shaders ]] && old=$(grep -h -m 1 -E "^#request $req( |$)" "$shaders/rc.glsl" \
                    "$shaders/smooth_parameters.glsl" 2>/dev/null | head -n 1 || true)
                [[ -n $old ]] && printf '%s- %s%s\n' "$red" "$old" "$off"
                printf '%s+ #request %s%s\n' "$green" "${args[++i]}" "$off" ;;
            *)
                printf '%s+ %s%s\n' "$green" "$a" "$off" ;;
        esac
    done
    if [[ -n $own ]]; then
        printf '\n%sIts own module files:%s\n' "$bold" "$off"
        (cd "$own" && find . -type f ! -name preset | sed 's|^\./|  |' | sort)
    fi
    if grep -q '^# pipe:' "$f"; then
        printf '\n%sWritten to its standard input:%s\n' "$bold" "$off"
        header "$f" pipe | sed 's/^/  /'
    fi
    printf '\n%sglava %s%s\n' "$dim" "$(shell_words "${args[@]}")" "$off"
    local state=${GALLERY_STATE:-}
    if [[ -n $state && -n $(running_slots "$1") ]]; then
        printf '\n%sRunning: enter turns it off%s\n' "$green" "$off"
    fi
    if [[ -n $state && -f $state/failed.$1 ]]; then
        printf '\n%sThe last run failed:%s\n' "$red" "$off"
        tail -n 8 "$state/failed.$1"
    fi
}

need_state() { [[ -n ${GALLERY_STATE:-} && -d $GALLERY_STATE ]] || { echo "gallery: no GALLERY_STATE" >&2; exit 1; }; }

close_slot() {
    local w=$GALLERY_STATE/w$1 p
    [[ -d $w ]] || return 0
    for p in "$w"/pid "$w"/signal.pid; do
        [[ -f $p ]] && kill "$(cat "$p")" 2>/dev/null || true
    done
    rm -rf "$w"
}

close_all() {
    need_state
    stop_demo
    local w
    for w in "$GALLERY_STATE"/w*; do
        [[ -d $w ]] && close_slot "${w##*/w}"
    done
    rm -f "$GALLERY_STATE/last"
}

# running_slots NAME: the slots of the windows showing the preset, one per line (not one closed by hand)
running_slots() {
    local w
    for w in "$GALLERY_STATE"/w*; do
        [[ -f $w/pid && -f $w/name && $(< "$w/name") == "$1" ]] || continue
        # a zombie (its window closed, nothing reaped it yet) is not running
        [[ $(ps -o stat= -p "$(< "$w/pid")" 2>/dev/null) == [!Z]* ]] || continue
        echo "${w##*/w}"
    done
}

# the demo's process, when it runs
running() { [[ $(ps -o stat= -p "$1" 2>/dev/null) == [!Z]* ]]; } # not one that ended and is not collected yet
demo_pid() {
    local pid
    pid=$(cat "$GALLERY_STATE/demo.pid" 2>/dev/null) || return 1
    running "$pid" && echo "$pid"
}

stop_demo() {
    local pid _
    if pid=$(demo_pid); then
        kill "$pid" 2>/dev/null || true
        # the process, not its pid file, which it removes before it ends
        for _ in {1..40}; do running "$pid" || break; sleep 0.05; done
        ! running "$pid" || kill -9 "$pid" 2>/dev/null || true
    fi
    # what one that was killed left; its glava and signal generator ended with it
    rm -rf "$GALLERY_STATE"/demo.*/ "$GALLERY_STATE/demo.pid" "$GALLERY_STATE/demo.json"
}

# demo NAME: start the demo at the preset in place of the gallery's windows, or stop it
toggle_demo() {
    need_state
    if demo_pid > /dev/null; then stop_demo; return; fi
    close_all
    rm -f "$GALLERY_STATE/demo.failed"
    "$here/gallery_demo.py" "$1" < /dev/null > /dev/null 2> "$GALLERY_STATE/demo.log" &
    local pid=$! _
    for _ in {1..30}; do
        [[ ! -f $GALLERY_STATE/demo.pid ]] || return 0
        kill -0 "$pid" 2>/dev/null || break
        sleep 0.1
    done
    kill -0 "$pid" 2>/dev/null || cp "$GALLERY_STATE/demo.log" "$GALLERY_STATE/failed.$1"
}

# toggle NAME: close the preset's windows when it is running, else run it in place of the window opened last
toggle_preset() {
    need_state
    stop_demo # picking a preset leaves demo mode
    local slots slot
    preset_file "$1" > /dev/null
    mapfile -t slots < <(running_slots "$1")
    (( ${#slots[@]} )) || { run_preset replace "$1"; return; }
    for slot in "${slots[@]}"; do
        close_slot "$slot"
        [[ $(cat "$GALLERY_STATE/last" 2>/dev/null) != "$slot" ]] || rm -f "$GALLERY_STATE/last"
    done
}

# run replace|add NAME
run_preset() {
    need_state
    local mode=$1 name=$2 f slot w args=() n style
    f=$(preset_file "$name")
    style=$(current_style "$name")
    if [[ $mode == replace && -f $GALLERY_STATE/last ]]; then
        slot=$(cat "$GALLERY_STATE/last")
        close_slot "$slot"
    else
        n=$(cat "$GALLERY_STATE/count" 2>/dev/null || echo 0)
        slot=$n
        echo $((n + 1)) > "$GALLERY_STATE/count"
    fi
    w=$GALLERY_STATE/w$slot
    mkdir -p "$w/config"
    echo "$name" > "$w/name"
    # a configuration directory of its own: the preset's modules, the installed rc.glsl and settings otherwise
    if [[ ${f##*/} == preset ]]; then
        (cd "$(dirname "$f")" && find . -mindepth 1 -maxdepth 1 ! -name preset -exec cp -r {} "$w/config/" \;)
    fi
    args=(--config-dir "$w/config"
          -r "setgeometry $((40 + 50 * (slot % 8))) $((60 + 40 * (slot % 8))) 640 360"
          -r "settitle \"GLava gallery: $name$([[ $style == own ]] || echo " ($style)")\""
          -r "setfocused false") # the keys stay with the list
    if [[ -f $GALLERY_STATE/synthetic ]]; then
        mkfifo "$w/audio.fifo"
        args+=(-a fifo -s "$w/audio.fifo")
        "$self" --signal "$w/audio.fifo" 22050 > /dev/null 2>&1 < /dev/null &
        echo $! > "$w/signal.pid"
    fi
    header "$f" pipe > "$w/stdin"
    mapfile -d '' -O "${#args[@]}" args < <(data args "$name" "$style")
    "$glava_bin" "${args[@]}" < "$w/stdin" > "$w/log" 2>&1 &
    echo $! > "$w/pid"
    echo "$slot" > "$GALLERY_STATE/last"
    rm -f "$GALLERY_STATE/failed.$name"
    sleep "${GALLERY_START_WAIT:-0.7}"
    if ! kill -0 "$(cat "$w/pid")" 2>/dev/null; then
        cp "$w/log" "$GALLERY_STATE/failed.$name"
        close_slot "$slot"
        rm -f "$GALLERY_STATE/last"
    fi
}

# change_style NAME +1|-1: the preset's next or previous style; its window, when it has one, takes it
change_style() {
    need_state
    data style "$1" "$2" > /dev/null
    refresh "$1"
}

# refresh NAME: its window anew, with the edits it has now (the demo takes them by itself)
refresh() {
    need_state
    local slots
    ! demo_pid > /dev/null || return 0
    mapfile -t slots < <(running_slots "$1")
    (( ${#slots[@]} )) || return 0
    echo "${slots[0]}" > "$GALLERY_STATE/last"
    run_preset replace "$1"
}

# rate NAME N: the preset in its current style
rate() {
    need_state
    if [[ $2 == - ]] && grep -q $'^own\t.*\t0$' < <(data styles "$1"); then
        data rate "$1" own - # a hidden preset, brought back
    else
        data rate "$1" "$(current_style "$1")" "$2"
    fi
}

rows() {
    if [[ -f ${GALLERY_STATE:-/nonexistent}/hidden ]]; then data rows --hidden; else data rows; fi
}

toggle_hidden() {
    need_state
    if [[ -f $GALLERY_STATE/hidden ]]; then rm -f "$GALLERY_STATE/hidden"; else : > "$GALLERY_STATE/hidden"; fi
}

audio_header() {
    local audio=default
    [[ -f $GALLERY_STATE/synthetic ]] && audio="generated signal"
    printf 'enter: run/stop  alt-enter: add  ctrl-x: close all\n'
    printf 'shift-left/right: style  alt-1/2/3: rate  alt-0: hide\n'
    printf 'ctrl-d: demo mode  alt-e: edit  alt-n: new  alt-s: save\n'
    printf 'alt-h: hidden  alt-r: report  ctrl-s: audio (%s)\n' "$audio"
}

toggle_audio() {
    need_state
    if [[ -f $GALLERY_STATE/synthetic ]]; then rm -f "$GALLERY_STATE/synthetic"; else : > "$GALLERY_STATE/synthetic"; fi
    audio_header
}

# signal FIFO RATE: interleaved s16 stereo at RATE, in real time, until the reader goes away: a tone sweeping up
# the spectrum on the left and down on the right, every six seconds, over a 55 Hz beat twice a second
signal() {
    command -v python3 > /dev/null || { echo "gallery: the generated signal needs python3" >&2; exit 1; }
    # exec: the pid the gallery records is the generator's, so closing a window stops it even when glava never
    # opened the FIFO (the generator then waits in open)
    exec python3 -I -c '
import math, os, random, struct, sys, time
path, rate = sys.argv[1], int(sys.argv[2])
fd = os.open(path, os.O_WRONLY)
frames, n, start = 512, 0, time.monotonic()
up = down = kick = 0.0
step = 2 * math.pi / rate
while True:
    buf = bytearray()
    for i in range(frames):
        s = (n + i) / rate
        pos = (s % 6.0) / 6.0
        up += step * 60 * 2 ** (pos * 7)           # 60 Hz to 7.7 kHz
        down += step * 60 * 2 ** ((1 - pos) * 7)
        kick += step * 55
        beat = 0.45 * math.exp(-(s % 0.5) * 18) * math.sin(kick)
        noise = 0.05 * (random.random() - 0.5)
        left, right = 0.35 * math.sin(up) + beat + noise, 0.35 * math.sin(down) + beat + noise
        buf += struct.pack("<hh", int(max(-1, min(1, left)) * 32000), int(max(-1, min(1, right)) * 32000))
    try:
        os.write(fd, buf)
    except BrokenPipeError:
        break
    n += frames
    ahead = n / rate - (time.monotonic() - start)
    if ahead > 0:
        time.sleep(ahead)
' "$1" "$2"
}

browse() {
    local c
    for c in fzf python3; do
        command -v "$c" > /dev/null || { echo "gallery: needs $c (see glava-gallery --help)" >&2; exit 1; }
    done
    c=$(fzf --version)
    if [[ $c =~ ^0\.([0-9]+) ]] && (( BASH_REMATCH[1] < 40 )); then
        echo "gallery: needs fzf 0.40 or later, this is $c" >&2
        exit 1
    fi
    GALLERY_STATE=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/glava-gallery.XXXXXX")
    export GALLERY_STATE
    trap 'close_all; rm -rf "$GALLERY_STATE"' EXIT
    local s reload listen=()
    # the demo moves the list's cursor through this socket; an fzf without sockets runs without
    grep -q 'listen.*SOCKET' < <(fzf --help 2>&1) && listen=(--listen="$GALLERY_STATE/fzf.sock")
    s=$(printf '%q' "$self")
    reload="reload-sync($s --rows)+refresh-preview"
    rows | fzf "${listen[@]}" --delimiter=$'\t' --with-nth=2 --prompt='preset> ' --no-sort --layout=reverse \
        --header="$(audio_header)" \
        --preview="$s --preview {1}" --preview-window='right,60%,wrap,nohidden' \
        --bind="enter:execute-silent($s --toggle {1})+refresh-preview" \
        --bind="alt-enter:execute-silent($s --run add {1})+refresh-preview" \
        --bind="ctrl-x:execute-silent($s --close-all)+refresh-preview" \
        --bind="shift-left:execute-silent($s --style {1} -1)+$reload" \
        --bind="shift-right:execute-silent($s --style {1} +1)+$reload" \
        --bind="alt-1:execute-silent($s --rate {1} 1)+$reload" \
        --bind="alt-2:execute-silent($s --rate {1} 2)+$reload" \
        --bind="alt-3:execute-silent($s --rate {1} 3)+$reload" \
        --bind="alt-0:execute-silent($s --rate {1} 0)+$reload" \
        --bind="alt-bspace:execute-silent($s --rate {1} -)+$reload" \
        --bind="ctrl-d:execute-silent($s --toggle-demo {1})+refresh-preview" \
        --bind="alt-e:execute-silent($s --edit {1})+$reload" \
        --bind="alt-n:execute-silent($s --edit)+$reload" \
        --bind="alt-s:execute-silent($s --save {1})+$reload" \
        --bind="alt-u:execute-silent($s --reset {1})+$reload" \
        --bind="alt-h:execute-silent($s --toggle-hidden)+$reload" \
        --bind="alt-r:execute($s --report | less -+F)" \
        --bind="ctrl-s:transform-header($s --toggle-audio)" || true
}

# in braces, so bash has read it all before it runs: a list left open outlives a change of this file (an update, an edit)
{
case ${1:-} in
    '')             browse ;;
    --list)         list ;;
    --args)         preset_args "$2" ;;
    --preview)      preview "$2" ;;
    --run)          run_preset "$2" "$3" ;;
    --toggle)       toggle_preset "$2" ;;
    --close-all)    close_all ;;
    --toggle-audio) toggle_audio ;;
    --toggle-demo)  toggle_demo "$2" ;;
    --demo)         exec "$here/gallery_demo.py" --focus "${@:2}" ;;
    --refresh)      refresh "$2" ;;
    --edit)         if [[ -n ${2:-} ]]; then exec "$here/gallery_editor.py" "$2"; else exec "$here/gallery_editor.py"; fi ;;
    --save)         exec "$here/gallery_editor.py" --save "$2" "$(current_style "$2")" ;;
    --reset)        data reset "$2"; refresh "$2" ;;
    --rows)         rows ;;
    --style)        change_style "$2" "$3" ;;
    --rate)         rate "$2" "$3" ;;
    --toggle-hidden) toggle_hidden ;;
    --report)       data report ;;
    --signal)       signal "$2" "$3" ;;
    --check)        data check ;;
    -h|--help|help) exec "$here/gallery_help.sh" help ;;
    manpage)        exec "$here/gallery_help.sh" manpage ;;
    completion)     exec "$here/gallery_help.sh" completion "${2:-}" ;;
    *)              echo "glava-gallery: unknown argument $1 (see glava-gallery --help)" >&2; exit 2 ;;
esac
exit
}
