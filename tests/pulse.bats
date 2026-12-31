#!/usr/bin/env bats
# PulseAudio capture against a private PulseAudio server with two null sinks (sinka, sinkb), on its own
# socket: PULSE_SERVER keeps glava and pactl away from the session's sound server.
# Needs pulseaudio, pactl and xvfb-run; skips without them.

load helpers

setup() {
    glava_setup
    command -v pulseaudio >/dev/null && command -v pactl >/dev/null && command -v xvfb-run >/dev/null \
        || skip "needs pulseaudio, pactl and xvfb-run"
    export PULSE_SERVER=unix:$SANDBOX/pulse.sock PULSE_RUNTIME_PATH=$SANDBOX/pulse-rt PULSE_STATE_PATH=$SANDBOX/pulse-state
    mkdir -p "$PULSE_RUNTIME_PATH" "$PULSE_STATE_PATH"
    cat > "$SANDBOX/pulse.pa" <<PA
load-module module-native-protocol-unix socket=$SANDBOX/pulse.sock auth-anonymous=1
load-module module-null-sink sink_name=sinka
load-module module-null-sink sink_name=sinkb
load-module module-null-sink sink_name=sinkc rate=48000
set-default-sink sinka
PA
    HOME=$SANDBOX pulseaudio -n -F "$SANDBOX/pulse.pa" --daemonize=no --exit-idle-time=-1 --use-pid-file=no \
        --disallow-exit --log-target=file:"$SANDBOX/pulse.log" 3>&- &
    PULSE_PID=$!
    for _ in $(seq 200); do pactl info >/dev/null 2>&1 && break; sleep 0.1; done
    pactl info >/dev/null 2>&1 || { cat "$SANDBOX/pulse.log"; return 1; }
}

teardown() {
    [[ -n ${GLAVA_PID:-} ]] && stop_glava
    [[ -n ${PULSE_PID:-} ]] && kill "$PULSE_PID" 2>/dev/null && wait "$PULSE_PID" 2>/dev/null
    if [[ -n ${SANDBOX:-} ]]; then glava_teardown; fi
}

# the source glava's record stream reads, by name
glava_source() {
    local idx
    idx=$(pactl list source-outputs short | awk '{ print $2; exit }')
    [ -n "$idx" ] || { echo none; return; }
    pactl list sources short | awk -v i="$idx" '$1 == i { print $2 }'
}

# wait_source NAME: up to 20 s for glava's stream to be on NAME (glava starting on a loaded runner, with
# the other suites' Xvfb displays compiling shaders in parallel, took more than 5)
wait_source() {
    for _ in $(seq 200); do [ "$(glava_source)" = "$1" ] && return 0; sleep 0.1; done
    echo "stream on $(glava_source), not $1"; cat "$SANDBOX/glava.log"; return 1
}

# wait_log TEXT: up to 20 s for glava's log to have a line with TEXT
wait_log() {
    for _ in $(seq 200); do grep -qF "$1" "$SANDBOX/glava.log" && return 0; sleep 0.1; done
    echo "no '$1' in the log"; cat "$SANDBOX/glava.log"; return 1
}

# start_glava SOURCE [ARG...]: glava on its own Xvfb display, recording SOURCE; GLAVA_PID is xvfb-run's
start_glava() {
    local source=$1
    shift
    GLAVA_WM_WAIT=0 xvfb-run -a -s "-screen 0 320x240x24" "$GLAVA" -r 'setgeometry 0 0 200 150' \
        -r "setsource $source" "$@" > "$SANDBOX/glava.log" 2>&1 3>&- &
    GLAVA_PID=$!
}

# descendants PID: every process under PID
descendants() {
    local c
    for c in $(pgrep -P "$1"); do echo "$c"; descendants "$c"; done
}

# stop_glava: TERM this test's glava (under xvfb-run, not another suite's glava from the same binary), and wait for
# xvfb-run to end, which takes its Xvfb down. GLAVA_PID may be a subshell bats forks around xvfb-run (its DEBUG trap
# keeps bash from exec'ing it): signalling that one's children would end xvfb-run alone, leaving glava and Xvfb behind.
stop_glava() {
    local pid=$GLAVA_PID g=() p
    GLAVA_PID=
    for p in $(descendants "$pid"); do [ "$(cat "/proc/$p/comm" 2>/dev/null)" = glava ] && g+=("$p"); done
    (( ${#g[@]} )) && kill -TERM "${g[@]}" 2>/dev/null
    for _ in $(seq 50); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    if kill -0 "$pid" 2>/dev/null; then
        (( ${#g[@]} )) && kill -KILL "${g[@]}" 2>/dev/null
        wait "$pid" 2>/dev/null
        return 1
    fi
    wait "$pid" 2>/dev/null
    return 0
}

@test "a named source stays when the default sink changes, waits with silence while gone, and comes back" {
    start_glava sinka.monitor
    wait_source sinka.monitor
    pactl set-default-sink sinkb
    sleep 1
    wait_source sinka.monitor
    # the source goes away: glava keeps running and says it waits
    pactl unload-module "$(pactl list modules short | awk '$2 == "module-null-sink" && /sink_name=sinka/ { print $1 }')"
    wait_log 'waiting for PulseAudio source "sinka.monitor"'
    kill -0 "$GLAVA_PID" || { cat "$SANDBOX/glava.log"; return 1; }
    # and it is read again once it is back, not the default sink's monitor
    pactl load-module module-null-sink sink_name=sinka >/dev/null
    wait_source sinka.monitor
    # the stream is up before glava logs it: wait for the line rather than read the log once
    wait_log 'PulseAudio source "sinka.monitor" opened'
    stop_glava || { echo "no exit on TERM"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "audio arrives as it is played, not a server buffer (up to 2 s) at a time" {
    # noise at the sink; each second's report counts the audio updates (UPS): about 86 (22050 Hz, 256 samples), and
    # 0 to 2 when the server holds audio back. 20 leaves room for a loaded machine
    timeout 60 pacat --playback -d sinka --format=s16le --rate=44100 --channels=2 < /dev/urandom 2>/dev/null 3>&- &
    local player=$! ok=
    start_glava sinka.monitor -m wave -r 'setprintframes true'
    wait_source sinka.monitor
    for _ in $(seq 200); do
        ok=$(sed -n 's/^FPS: .*UPS: \([0-9.]*\).*/\1/p' "$SANDBOX/glava.log" | awk '$1 > 20 { n++ } END { print n + 0 }')
        [ "$ok" -ge 3 ] && break
        sleep 0.1
    done
    kill "$player" 2>/dev/null; wait "$player" 2>/dev/null || true
    [ "$ok" -ge 3 ] || { cat "$SANDBOX/glava.log"; return 1; }
    stop_glava || { echo "no exit on TERM"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "a suspended sink is silence, not a frozen picture, and its audio comes back" {
    timeout 60 pacat --playback -d sinka --format=s16le --rate=44100 --channels=2 < /dev/urandom 2>/dev/null 3>&- &
    local player=$!
    start_glava sinka.monitor -m wave -r 'setprintframes true' -r 'setidle 0'
    wait_source sinka.monitor
    # moving N: N more reports with over 20 updates a second, within 20 s
    moving() {
        local from _ n
        from=$(grep -c '^FPS: ' "$SANDBOX/glava.log" || true)
        for _ in $(seq 200); do
            n=$(sed -n 's/^FPS: .*UPS: \([0-9.]*\).*/\1/p' "$SANDBOX/glava.log" | awk -v f="$from" 'NR > f + 1 && $1 > 20 { n++ } END { print n + 0 }')
            [ "$n" -ge "$1" ] && return 0
            sleep 0.1
        done
        echo "no updates"; tail -n 20 "$SANDBOX/glava.log"; return 1
    }
    moving 2
    pactl suspend-sink sinka 1
    moving 3
    pactl suspend-sink sinka 0
    moving 2
    kill "$player" 2>/dev/null; wait "$player" 2>/dev/null || true
    stop_glava || { echo "no exit on TERM"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "setsource auto follows the default sink" {
    start_glava auto
    wait_source sinka.monitor
    pactl set-default-sink sinkb
    wait_source sinkb.monitor
    stop_glava || { echo "no exit on TERM"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "the server restarting is waited for, not fatal" {
    start_glava sinka.monitor
    wait_source sinka.monitor
    kill "$PULSE_PID"; wait "$PULSE_PID" 2>/dev/null
    sleep 1
    kill -0 "$GLAVA_PID" || { echo "glava exited with the server"; cat "$SANDBOX/glava.log"; return 1; }
    HOME=$SANDBOX pulseaudio -n -F "$SANDBOX/pulse.pa" --daemonize=no --exit-idle-time=-1 --use-pid-file=no \
        --disallow-exit --log-target=file:"$SANDBOX/pulse.log" 3>&- &
    PULSE_PID=$!
    wait_source sinka.monitor
    stop_glava || { echo "no exit on TERM"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "capture at rc.glsl's 22050 Hz leaves a 48000 Hz device at its rate (upstream #158), at a rate that divides it" {
    rate() { pactl list sinks short | awk '$2 == "sinkc" { print $6 }'; }
    [ "$(rate)" = 48000Hz ] || { pactl list sinks short; return 1; }
    start_glava sinkc.monitor
    wait_source sinkc.monitor
    wait_log "capturing at 24000 Hz rather than 22050 Hz"
    [ "$(pactl list source-outputs short | awk '{ print $7; exit }')" = 24000Hz ] || { pactl list source-outputs short; return 1; }
    [ "$(rate)" = 48000Hz ] || { echo "sinkc at $(rate)"; return 1; }
    stop_glava || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(rate)" = 48000Hz ] || { echo "sinkc at $(rate) after"; return 1; }
}

@test "setsource auto waits for a server that is not up yet, then records the default sink's monitor" {
    kill "$PULSE_PID"; wait "$PULSE_PID" 2>/dev/null
    start_glava auto
    sleep 2
    kill -0 "$GLAVA_PID" || { echo "glava exited without a server"; cat "$SANDBOX/glava.log"; return 1; }
    HOME=$SANDBOX pulseaudio -n -F "$SANDBOX/pulse.pa" --daemonize=no --exit-idle-time=-1 --use-pid-file=no \
        --disallow-exit --log-target=file:"$SANDBOX/pulse.log" 3>&- &
    PULSE_PID=$!
    wait_source sinka.monitor
    stop_glava || { echo "no exit on TERM"; cat "$SANDBOX/glava.log"; return 1; }
}
