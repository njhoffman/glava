#!/usr/bin/env bash
# Browse GLava's example presets: an fzf list whose preview shows what each preset demonstrates and the settings
# that make it, against the installed defaults. Each preset runs in its own GLava window with a configuration
# directory of its own, so ~/.config/glava is never read or changed.
#
#   examples/gallery.sh                    (installed as glava-gallery, see its --help)
#   examples/gallery.sh --demo [PRESET]    demo mode without the list
#
#   enter       run the preset, replacing the window opened last; on a preset that is running, turn it off
#   f1          every key, in the preview; ctrl-\ a menu of what can be done with the preset
#   alt-enter   run it in another window, beside the others
#   shift-left, shift-right    the previous or next color style (on a running preset, in its window too)
#   alt-1, alt-2, alt-3        rate the preset in its current style; alt-0 hides it, and has it removed when presets
#                              are next built (in its own colors: the whole preset, else just that style of it);
#                              alt-backspace takes the rating back
#   ctrl-d      demo mode: the presets one after another from this one, 20 seconds each, with the preset's name over
#               the window; keys work in the window (? lists them), and the list follows. ctrl-d again, or enter
#               on a preset, leaves it
#   ctrl-e      edit the preset in rofi menus (alt-N: a new one); a change shows at once where it runs
#   alt-s       save its edits, over it or under a new name; alt-u drops them
#   alt-h       show the hidden presets too (alt-backspace brings one back), or hide them again
#   alt-r       what the ratings say: the modules, styles and settings liked best, and pairs to try next
#   ctrl-x      close every window the gallery opened (quitting closes them too)
#   alt-l       the presets' names over their windows, or not
#   alt-a       the audio of the windows, open ones too: automatic (the default output while it plays, else one that
#               does), each output that plays, or a generated signal (tones sweeping across the spectrum over a beat)
#               for a machine that plays nothing. See gallery_audio.py
#   ctrl-y      copy the preset's name; alt-y the glava command it stands for
#   ctrl-r      read the presets again
#
# The list has the colors, borders and prompt of your own fzf options (FZF_DEFAULT_OPTS_FILE, FZF_DEFAULT_OPTS), and a
# plain look of its own without any.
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
    bold=$'\e[1m' red=$'\e[38;5;203m' green=$'\e[38;5;114m' gold=$'\e[38;5;221m' dim=$'\e[2m' off=$'\e[0m'
    lit=$'\e[38;5;43m' unlit=$'\e[38;5;240m' accent=$'\e[38;5;45m'
else
    bold='' red='' green='' gold='' dim='' off='' lit='' unlit='' accent=''
fi

# what the list's keys do: key, group, the action's word for ctrl-\\ ("-": not in that menu), what it does
keys() {
    cat <<'KEYS'
enter	Windows	toggle	run the preset, or turn it off
alt-enter	Windows	add	run it beside the others
ctrl-x	Windows	close-all	close every window
ctrl-d	Windows	toggle-demo	demo mode, from this preset on
alt-l	Windows	toggle-labels	the presets' names over their windows, or not
alt-a	Windows	toggle-audio	the next audio source
shift-left	Look	style -1	the previous color style
shift-right	Look	style +1	the next color style
ctrl-e	Look	edit	edit the preset
alt-N	Look	new	make a new one
alt-s	Look	save	save its edits
alt-u	Look	reset	drop its edits
alt-1	Ratings	rate 1	rate it 1
alt-2	Ratings	rate 2	rate it 2
alt-3	Ratings	rate 3	rate it 3
alt-0	Ratings	rate 0	hide it, and have it removed later
alt-bspace	Ratings	rate -	take its rating back
alt-h	Ratings	toggle-hidden	show the hidden presets, or not
alt-r	Ratings	report	what the ratings say
ctrl-y	List	copy	copy the preset's name
alt-y	List	copy-command	copy the glava command it stands for
ctrl-r	List	-	read the presets again
f1	List	-	these keys, or the preset again
ctrl-\	List	-	a menu of these actions
esc	List	-	leave, and close the windows
KEYS
}

show_keys() {
    local key group _ what last=''
    while IFS=$'\t' read -r key group _ what; do
        [[ $group == "$last" ]] || printf '%s%s%s%s\n' "${last:+$'\n'}" "$bold" "$group" "$off"
        last=$group
        printf '  %s%-12s%s %s\n' "$green" "$key" "$off" "$what"
    done < <(keys)
}

# the list's look is the user's: colors, borders and prompt come from their fzf options. Without any, a plain one, of what
# this fzf knows (Ubuntu 24.04 has 0.44): an option it does not know keeps the list from opening
look=(--ansi)
fit_look() {
    local minor=999
    [[ $(fzf --version 2>/dev/null) =~ ^0\.([0-9]+) ]] && minor=${BASH_REMATCH[1]}
    # the file is read from 0.48 on
    if [[ -n ${FZF_DEFAULT_OPTS:-} ]] || { [[ -n ${FZF_DEFAULT_OPTS_FILE:-} ]] && (( minor >= 48 )); }; then return; fi
    look+=(--layout=reverse --border=rounded)
    if (( minor >= 42 )); then look+=(--info=inline-right); else look+=(--info=inline); fi
    (( minor < 52 )) || look+=(--highlight-line)
}

# actions NAME: a menu of them over the list; the one picked runs
actions() {
    need_state
    fit_look
    local pick word arg
    pick=$(keys | awk -F '\t' -v d="$dim" -v o="$off" '$3 != "-" { printf "%s\t%-48s %s%s%s\n", $3, $4, d, $1, o }' \
        | fzf "${look[@]}" --delimiter=$'\t' --with-nth=2 --border-label=" $1: actions " --no-multi \
            --preview-window=hidden) || return 0
    read -r word arg <<< "${pick%%$'\t'*}"
    case $word in
        add)        run_preset add "$1" ;;
        copy-command) copy "$1" command > /dev/null ;;
        copy)       copy "$1" > /dev/null ;;
        new)        "$self" --edit ;;
        report)     "$self" --report | less -+F ;;
        style|rate) "$self" "--$word" "$1" "$arg" ;;
        *)          "$self" "--$word" "$1" ;;
    esac
}

# stars N: a rating of 1 to 3
stars() { printf '%.*s' "$1" '★★★'; printf '%.*s' "$(( 3 - $1 ))" '☆☆☆'; }

preview() {
    if [[ -n ${GALLERY_STATE:-} && -f $GALLERY_STATE/keys ]]; then show_keys; return; fi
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
    styles=$(data styles "$1")
    local state=○ left right title marks='not rated' width=${FZF_PREVIEW_COLUMNS:-80} rule cost
    # its module, and at the right whether it runs; its rating and style; its title and name
    left=$module right='○ not running'
    [[ -z ${GALLERY_STATE:-} || -z $(running_slots "$1") ]] || { state=● right='● running'; }
    printf '%s%s%s%*s%s%s%s\n' "$dim" "$left" "$off" $(( width > ${#left} + ${#right} + 2 ? width - ${#left} - ${#right} : 2 )) '' \
        "$([[ $state == ● ]] && echo "$green" || echo "$dim")" "$right" "$off"
    rating=$(awk -F '\t' -v s="$style" '$1 == s { print $4 }' <<< "$styles")
    case $rating in
        '') ;;
        0)  marks='rated 0 (hidden)' ;;
        *)  marks=$(stars "$rating") ;;
    esac
    printf '%s%s%s   style %s: %s\n' "$([[ -z $rating ]] && echo "$dim" || echo "$gold")" "$marks" "$off" \
        "$(awk -F '\t' -v s="$style" '$1 == s { n = NR } END { print n "/" NR }' <<< "$styles")" \
        "$(awk -F '\t' -v s="$style" '$1 == s { print $2 ($3 == "dynamic" ? ", moving" : "") }' <<< "$styles")"
    title=$(header "$f" title)
    printf '%s%s%s   %s%s%s\n' "$bold" "$title" "$off" "$dim" "$1" "$off"
    cost=$("$here/gallery_bench.py" --show "$1")
    [[ -z $cost ]] || printf '%s%s%s\n' "$dim" "$cost" "$off"
    printf -v rule '%*s' "$width" ''
    printf '%s%s%s\n' "$dim" "${rule// /─}" "$off"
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
    state=${GALLERY_STATE:-}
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
          -r "setfocused false" # the keys stay with the list
          --status-fd=9)
    # gallery_label.py writes it over the window
    { printf '%s\n' "$name"; [[ $style == own ]] || awk -F '\t' -v s="$style" '$1 == s { print $2 }' < <(data styles "$name")
    } > "$w/label"
    if [[ -f $GALLERY_STATE/synthetic ]]; then
        mkfifo "$w/audio.fifo"
        args+=(-a fifo -s "$w/audio.fifo")
        "$self" --signal "$w/audio.fifo" 22050 > /dev/null 2>&1 < /dev/null &
        echo $! > "$w/signal.pid"
    else
        mapfile -d '' -O "${#args[@]}" args < <(audio args)
    fi
    header "$f" pipe > "$w/stdin"
    mapfile -d '' -O "${#args[@]}" args < <(data args "$name" "$style")
    "$glava_bin" "${args[@]}" < "$w/stdin" > "$w/log" 2>&1 9> "$w/status" &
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

audio() { "$here/gallery_audio.py" "$@"; }

# the bar under the list: its switches, lit when they are on, what the windows listen to, and the keys to start with
status_line() {
    local sep="  $unlit|$off  " demo=$unlit hidden=$unlit names=$lit keys=$unlit
    [[ -z ${GALLERY_STATE:-} ]] || {
        ! demo_pid > /dev/null || demo=$lit
        [[ ! -f $GALLERY_STATE/hidden ]] || hidden=$lit
        [[ ! -f $GALLERY_STATE/nolabels ]] || names=$unlit
        [[ ! -f $GALLERY_STATE/keys ]] || keys=$lit
    }
    printf '%s' "${demo}demo$off  ${names}names$off  ${hidden}hidden$off$sep${accent}audio: $(audio label)$off" \
        "$sep${keys}f1 keys$off  ${unlit}ctrl-"$'\\'" actions$off"
    echo
}

# copy NAME [command]: the preset's name, or the glava command it stands for, to the clipboard; says what it did
copy() {
    local text=$1 args tool
    if [[ ${2:-} == command ]]; then
        mapfile -d '' args < <(data args "$1" "$(current_style "$1")")
        text="glava $(shell_words "${args[@]}")"
    fi
    for tool in "${WAYLAND_DISPLAY:+wl-copy}" "xsel -ib" "xclip -selection clipboard"; do
        command -v "${tool%% *}" > /dev/null || continue
        # shellcheck disable=SC2086 # a command and its switches
        printf '%s' "$text" | $tool > /dev/null 2>&1 && { printf '%scopied %s%s\n' "$lit" "$text" "$off"; return; }
    done
    printf '%scannot copy: needs wl-copy, xsel or xclip%s\n' "$red" "$off"
}

# the windows that are open again, with the audio there is now
restart_windows() {
    local w slot name
    ! demo_pid > /dev/null || return 0 # it follows by itself
    for w in "$GALLERY_STATE"/w*; do
        slot=${w##*/w}
        [[ -f $w/name ]] || continue
        name=$(< "$w/name")
        running "$(cat "$w/pid" 2>/dev/null)" || continue
        echo "$slot" > "$GALLERY_STATE/last"
        run_preset replace "$name"
    done
}

toggle_audio() {
    need_state
    audio next
    restart_windows
    status_line
}

# audio_changed [windows]: gallery_audio.py found another output playing, or this one silent
audio_changed() {
    need_state
    [[ ${1:-} != windows ]] || restart_windows
    [[ -S $GALLERY_STATE/fzf.sock ]] || return 0
    python3 -I - "$GALLERY_STATE/fzf.sock" "$([[ -f $GALLERY_STATE/footer ]] && echo footer || echo header)" \
        "$(status_line)" <<'PY' || true
import socket, sys
path, where, text = sys.argv[1:]
body = ("change-%s:%s" % (where, text)).encode()
with socket.socket(socket.AF_UNIX) as s:
    s.settimeout(1)
    s.connect(path)
    s.sendall(b"POST / HTTP/1.1\r\nHost: localhost\r\nContent-Length: %d\r\nConnection: close\r\n\r\n" % len(body) + body)
    s.recv(4096)
PY
}

# toggle_file NAME: one of the list's switches, a file in the state directory
toggle_file() {
    need_state
    if [[ -f $GALLERY_STATE/$1 ]]; then rm -f "${GALLERY_STATE:?}/${1:?}"; else : > "$GALLERY_STATE/$1"; fi
}

# signal FIFO RATE: interleaved s16 stereo at RATE, in real time, until the reader goes away: a tone sweeping up
# the spectrum on the left and down on the right, every six seconds, over a 55 Hz beat twice a second. The
# tones swell and fade every three seconds: at one level they would pin the VU meters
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
        swell = 0.03 + 0.32 * (0.5 - 0.5 * math.cos(s * math.tau / 3))
        beat *= 0.2 + 2.3 * swell
        left, right = swell * math.sin(up) + beat + noise, swell * math.sin(down) + beat + noise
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
    fit_look
    GALLERY_STATE=$(mktemp -d "${XDG_RUNTIME_DIR:-/tmp}/glava-gallery.XXXXXX")
    export GALLERY_STATE
    trap 'close_all; rm -rf "$GALLERY_STATE"' EXIT
    local s reload listen=()
    # the demo moves the list's cursor through this socket; an fzf without sockets runs without
    grep -q 'listen.*SOCKET' < <(fzf --help 2>&1) && listen=(--listen="$GALLERY_STATE/fzf.sock")
    s=$(printf '%q' "$self")
    reload="reload-sync($s --rows)+refresh-preview"
    audio now
    "$here/gallery_audio.py" watch $$ < /dev/null > /dev/null 2>&1 &
    "$here/gallery_label.py" < /dev/null > "$GALLERY_STATE/label.log" 2>&1 & # without GTK it says so there, and ends
    local foot=header
    if grep -q -- '--footer=' < <(fzf --help 2>&1); then foot=footer; : > "$GALLERY_STATE/footer"; fi
    export GALLERY_COLOR=1
    # the bar again after a switch, and after a copy's message (bg-transform: fzf 0.63)
    local bar="transform-$foot($s --status-line)" later=''
    ! grep -q -- "bg-transform" < <(fzf --man < /dev/null 2>&1) || later="+bg-transform-$foot(sleep 2; $s --status-line)"
    rows | fzf "${listen[@]}" "${look[@]}" --delimiter=$'\t' --with-nth=2 --no-sort --no-multi \
        --border-label=' glava gallery ' "--$foot=$(status_line)" \
        --preview="$s --preview {1}" --preview-window='down,45%,wrap,nohidden,border-top' \
        --bind="f1:execute-silent($s --toggle-keys)+refresh-preview+$bar" \
        --bind="ctrl-\\:execute($s --actions {1})+$reload+$bar" \
        --bind="alt-l:execute-silent($s --toggle-labels)+$bar" \
        --bind="enter:execute-silent($s --toggle {1})+$reload+$bar" \
        --bind="alt-enter:execute-silent($s --run add {1})+$reload" \
        --bind="ctrl-x:execute-silent($s --close-all)+$reload+$bar" \
        --bind="shift-left:execute-silent($s --style {1} -1)+$reload" \
        --bind="shift-right:execute-silent($s --style {1} +1)+$reload" \
        --bind="alt-1:execute-silent($s --rate {1} 1)+$reload" \
        --bind="alt-2:execute-silent($s --rate {1} 2)+$reload" \
        --bind="alt-3:execute-silent($s --rate {1} 3)+$reload" \
        --bind="alt-0:execute-silent($s --rate {1} 0)+$reload" \
        --bind="alt-bspace:execute-silent($s --rate {1} -)+$reload" \
        --bind="ctrl-d:execute-silent($s --toggle-demo {1})+$reload+$bar" \
        --bind="ctrl-e:execute-silent($s --edit {1})+$reload" \
        --bind="alt-N:execute-silent($s --edit)+$reload" \
        --bind="alt-s:execute-silent($s --save {1})+$reload" \
        --bind="alt-u:execute-silent($s --reset {1})+$reload" \
        --bind="alt-h:execute-silent($s --toggle-hidden)+$reload+$bar" \
        --bind="alt-r:execute($s --report | less -+F)" \
        --bind="ctrl-r:$reload+$bar" \
        --bind="ctrl-y:transform-$foot($s --copy {1})$later" \
        --bind="alt-y:transform-$foot($s --copy {1} command)$later" \
        --bind="alt-a:transform-$foot($s --toggle-audio)" || true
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
    --copy)         copy "$2" "${3:-}" ;;
    --toggle-demo)  toggle_demo "$2" ;;
    --demo)         exec "$here/gallery_demo.py" --focus "${@:2}" ;;
    --bench)        exec "$here/gallery_bench.py" "${@:2}" ;;
    web)            exec "$here/gallery_web.py" "${@:2}" ;;
    --runs=*|--size=*|--show) exec "$here/gallery_bench.py" "$@" ;; # likewise of --bench
    --port=*|--open|--record) exec "$here/gallery_web.py" "$@" ;; # and of web
    --all|--jobs=*|--keep=*) exec "$here/gallery_test.py" "$@" ;; # the switches of --test, before it or without
    --refresh)      refresh "$2" ;;
    --edit)         if [[ -n ${2:-} ]]; then exec "$here/gallery_editor.py" "$2"; else exec "$here/gallery_editor.py"; fi ;;
    --save)         exec "$here/gallery_editor.py" --save "$2" "$(current_style "$2")" ;;
    --reset)        data reset "$2"; refresh "$2" ;;
    --rows)         rows ;;
    --style)        change_style "$2" "$3" ;;
    --rate)         rate "$2" "$3" ;;
    --toggle-hidden) toggle_hidden ;;
    --toggle-labels) toggle_file nolabels ;;
    --toggle-keys)  toggle_file keys ;;
    --actions)      actions "$2" ;;
    --status-line)  need_state; status_line ;;
    --audio-changed) audio_changed "${2:-}" ;;
    --test)         exec "$here/gallery_test.py" "${@:2}" ;;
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
