# shellcheck shell=bash
# Sourced by the screenshot scripts render.bats writes and runs on its own Xvfb display. Run glava there
# with -r 'setprintframes true' and its output in a log: it reports its frames once a second, so the
# scripts can wait for drawing to happen instead of sleeping a fixed time, and a test that expects
# nothing lit cannot pass on a screenshot taken before glava drew.

# wait_frames LOG N PID: up to 20 s until LOG has N frame reports in all; fails when it does not, or
# when PID has exited
wait_frames() {
    local _
    for _ in $(seq 200); do
        (( $(grep -c 'FPS: ' "$1") >= $2 )) && return 0
        kill -0 "$3" 2>/dev/null || break
        sleep 0.1
    done
    (( $(grep -c 'FPS: ' "$1") >= $2 ))
}

# shoot PNG: the whole screen, as PNG
shoot() {
    xwd -root -silent | convert xwd:- "$1"
}

# wait_log LOG TEXT PID: up to 20 s until LOG has a line with TEXT; fails when it does not, or when PID has exited
wait_log() {
    local _
    for _ in $(seq 200); do
        grep -qF "$2" "$1" && return 0
        kill -0 "$3" 2>/dev/null || break
        sleep 0.1
    done
    grep -qF "$2" "$1"
}
