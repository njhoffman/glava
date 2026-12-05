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
