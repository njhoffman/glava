#!/usr/bin/env bats
# Window creation, shader compilation and rendering.
#
# Each glava run gets its own Xvfb display (software GL, llvmpipe), so nothing
# opens on the desktop and these run in every `just test` where xvfb-run is
# installed. GLAVA_TEST_RENDER=1 uses the real display instead (the GPU's
# driver); the tests that need Xvfb's server options still use Xvfb.
# Needs a standalone build, which finds shaders in-tree.

load helpers

# A hung test (an Xvfb that never comes up, a stuck screenshot) fails by name after this many seconds, with
# everything it started killed, instead of the whole suite running into meson's 900 s limit unexplained.
# The slowest test takes about 30 s under ASan on a CI runner.
export BATS_TEST_TIMEOUT=${BATS_TEST_TIMEOUT:-180}

# xvfb_run SCREEN CMD...: CMD on a fresh Xvfb display with SCREEN (WxHxD) and the extra server arguments in
# XVFB_ARGS, bounded: xvfb-run waits for the server without a limit of its own
xvfb_run() {
    local screen=$1
    shift
    local rc=0
    GLAVA_XVFB_STUCK="$SANDBOX/stuck" \
        timeout -k 10 120 xvfb-run -a -s "-screen 0 $screen ${XVFB_ARGS:-}" "$@" 3>&- || rc=$? # see xvfb-run in helpers.bash
    # out of time: what was stuck, to the test output itself (callers discard this function's)
    (( rc != 124 && rc != 137 )) || tail -n 25 "$SANDBOX/stuck" "$SANDBOX"/*.log "$SANDBOX"/*.jsonl 2>/dev/null | sed 's/^/# /' >&3
    xvfb_reap
    return $rc
}

setup() {
    if [ "${GLAVA_TEST_RENDER:-}" = 1 ]; then
        DISPLAY_MODE=real
    elif command -v xvfb-run >/dev/null 2>&1; then
        DISPLAY_MODE=xvfb
    else
        skip "needs xvfb-run, or GLAVA_TEST_RENDER=1 for the real display"
    fi
    glava_setup
    [ "$STANDALONE" = 1 ] || skip "needs a standalone build"
    # Audio from a FIFO nobody writes to: silence, with no audio server (CI has none)
    mkfifo "$SANDBOX/audio.fifo"
    AUDIO=(-a fifo -r "setsource $SANDBOX/audio.fifo")
}
teardown() { if [[ -n ${SANDBOX:-} ]]; then glava_teardown; fi; }

# xvfb SERVER_ARGS CMD...: CMD on a fresh Xvfb display started with SERVER_ARGS
xvfb() {
    local args=$1
    shift
    XVFB_ARGS=$args xvfb_run 640x480x24 "$@"
}

# on_display CMD...: CMD on the display this run uses. Xvfb has no window manager,
# so glava is told not to wait for one.
on_display() {
    if [ "$DISPLAY_MODE" = real ]; then
        "$@"
    else
        GLAVA_WM_WAIT=0 xvfb "" "$@"
    fi
}

# Render 10 frames with the given glava arguments; GLAVA_BENCH ends the run
render() {
    GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run on_display timeout -k 10 60 "$GLAVA" "${AUDIO[@]}" \
        -r 'setgeometry 0 0 200 150' -r 'setswap 0' "$@"
}

assert_rendered() {
    [[ $output != *"compilation failed"* ]] || { echo "$output"; return 1; }
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *'GLAVA_BENCH {"frames": 10'* ]] || { echo "$output"; return 1; }
}

@test "the default configuration renders" {
    render
    assert_rendered
}

@test "SAMPLE_RANGE 1.0, the whole FFT, renders in every sampling mode (upstream #166)" {
    # the shader's loops never ended: no frame, and only SIGKILL stopped glava
    local mode
    for mode in average maximum hybrid; do
        render -m bars -D SAMPLE_RANGE=1.0 -D SAMPLE_MODE=$mode
        assert_rendered || { echo "SAMPLE_MODE $mode"; return 1; }
    done
    render -m bars -D SAMPLE_RANGE=1.0 -r 'setsmoothpass false'
    assert_rendered
}

@test "a user module that declares its own #version compiles (upstream #261)" {
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/redmod"
    printf '#version 330 core\nout vec4 fragColor;\nvoid main() {\n    fragColor = vec4(1.0, 0.0, 0.0, 1.0);\n}\n' \
        > "$USERDIR/redmod/1.frag"
    render -m redmod
    assert_rendered
}

@test "a user module without #version still compiles" {
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/plainmod"
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(0.0, 1.0, 0.0, 1.0); }\n' > "$USERDIR/plainmod/1.frag"
    render -m plainmod
    assert_rendered
}

@test "an entry that never sets setxwintype opens a window (no NULL window type)" {
    "$GLAVA" --copy-config >/dev/null
    printf '#request mod bars\n' > "$USERDIR/minimal.glsl"
    render -e minimal.glsl
    assert_rendered
}

@test "without a window manager glava waits GLAVA_WM_WAIT seconds, then renders" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    GLAVA_WM_WAIT=1 GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run xvfb "" timeout 60 "$GLAVA" "${AUDIO[@]}" \
        -r 'setgeometry 0 0 200 150' -r 'setswap 0'
    assert_rendered
    [[ $output == *"no EWMH window manager after 1s, continuing without one"* ]]
}

@test "native transparency without an alpha visual falls back to an opaque window" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    # Without RENDER no visual reports an alpha channel
    GLAVA_WM_WAIT=0 GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run xvfb "-extension RENDER" timeout 60 "$GLAVA" "${AUDIO[@]}" \
        -r 'setgeometry 0 0 200 150' -r 'setswap 0' -r 'setopacity native'
    assert_rendered
    [[ $output == *"native transparency is unavailable, using an opaque window"* ]]
}

@test "an opaque window needs no RENDER extension" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    GLAVA_WM_WAIT=0 GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run xvfb "-extension RENDER" timeout 60 "$GLAVA" "${AUDIO[@]}" \
        -r 'setgeometry 0 0 200 150' -r 'setswap 0' -r 'setopacity none'
    assert_rendered
    [[ $output != *"transparency is unavailable"* ]]
}

@test "the built-in pixel test (--run-tests) passes" {
    "$GLAVA" --version | grep -q '(debug' || skip "--run-tests exists only in debug builds"
    # Test mode renders offscreen into a framebuffer object; a GLX pixmap at the wrong depth failed with
    # BadMatch on NVIDIA and under Xvfb. Standalone builds find shaders/glava/test relative to the cwd.
    cd "$SRCDIR/glava"
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --run-tests
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *"Reading pixels from final framebuffer"* ]]
}

@test "-s picks the FIFO to read" {
    render -a fifo -s "$SANDBOX/audio.fifo"
    assert_rendered
}

@test "-s is applied after rc.glsl and earlier requests" {
    # a path that is not a FIFO fails at startup, so the error names the source glava used
    : > "$SANDBOX/not-a.fifo"
    render -a fifo -r "setsource $SANDBOX/audio.fifo" -s "$SANDBOX/not-a.fifo"
    [ "$status" -ne 0 ]
    [[ $output == *"FIFO audio source \"$SANDBOX/not-a.fifo\" is not a FIFO"* ]] || { echo "$output"; return 1; }
}

@test "an unknown module is an error, not an empty window" {
    render -m nosuchmodule
    [ "$status" -ne 0 ]
    [ "$status" -ne 124 ] || { echo "timed out: $output"; return 1; }
    [[ $output == *"no module 'nosuchmodule'"*"--list=modules"* ]] || { echo "$output"; return 1; }
}

@test "a user module loads without a user rc.glsl (as --list=modules shows it)" {
    # No --copy-config: the entry comes from the system directory, the module from the user's
    mkdir -p "$USERDIR/solomod"
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(0.0, 0.0, 1.0, 1.0); }\n' > "$USERDIR/solomod/1.frag"
    [ ! -e "$USERDIR/rc.glsl" ]
    "$GLAVA" --list=modules | grep -qx $'solomod\tuser'
    render -v -m solomod
    assert_rendered
    [[ $output == *"Loading module: 'solomod' ("*"/solomod')"* ]] || { echo "$output"; return 1; }
    [[ $output != *"shaders/glava/solomod"* ]]
}

@test "setmirror reaches modules as _CHANNELS (upstream #207)" {
    # A module that refuses to compile in mono: setmirror false renders, setmirror true fails on its #error
    mkdir -p "$USERDIR/monoprobe"
    printf 'out vec4 fragColor;\n#if _CHANNELS == 1\n#error mono_seen\n#endif\nvoid main() { fragColor = vec4(1.0); }\n' \
        > "$USERDIR/monoprobe/1.frag"
    render -r 'setmirror false' -m monoprobe
    assert_rendered
    render -r 'setmirror true' -m monoprobe
    [ "$status" -ne 0 ]
    [[ $output == *"mono_seen"* ]] || { echo "$output"; return 1; }
}

# A copy of bars.glsl whose colors are --pipe bindings written as the user's lines
pipe_bars() {
    "$GLAVA" --copy-config >/dev/null
    if [ -L "$USERDIR/bars.glsl" ]; then cp --remove-destination "$(readlink -f "$USERDIR/bars.glsl")" "$USERDIR/bars.glsl"; fi
    python3 - "$USERDIR/bars.glsl" "$1" <<'PY'
import re, sys
path, color = sys.argv[1], sys.argv[2]
s = open(path).read()
s = re.sub(r'^#define COLOR .*$', lambda _: color, s, count=1, flags=re.M)
s = re.sub(r'^#define BAR_OUTLINE @bg:.*$', '#define BAR_OUTLINE vec4(COLOR.rgb * 1.5, COLOR.a)', s, count=1, flags=re.M)
open(path, 'w').write(s)
PY
}

@test "a gradient of two --pipe bindings in parentheses compiles (upstream #227)" {
    pipe_bars $'#define C1 (@fg:#3366b2)\n#define C2 (@bg:#a0a0b2)\n#define COLOR mix(C1, C2, clamp(d / GRADIENT, 0, 1))'
    render -m bars --pipe=fg --pipe=bg < /dev/null
    assert_rendered
}

@test "a --pipe binding that ends its line keeps the line break" {
    pipe_bars $'#define C1 @fg:#3366b2\n#define COLOR mix(C1, #a0a0b2, clamp(d / GRADIENT, 0, 1))'
    render -m bars --pipe=fg < /dev/null
    assert_rendered
}

# capture_bars WIDTH ARGS...: render bars WIDTH px wide on Xvfb with loud noise, screenshot to $SANDBOX/shot.png
capture_bars() {
    local width=$1
    shift
    need_shots
    local args=
    (( $# == 0 )) || printf -v args '%q ' "$@" # with no arguments, %q makes '', an argument of its own
    cat > "$SANDBOX/shot.sh" <<SH
timeout 30 python3 -I -c '
import os, random, time
fd = os.open("$SANDBOX/audio.fifo", os.O_WRONLY)
end = time.time() + 25
try:
    while time.time() < end:
        os.write(fd, bytes(random.getrandbits(8) for _ in range(4096)))
        time.sleep(0.01)
except BrokenPipeError:
    pass
' &
writer=\$!
GLAVA_WM_WAIT=0 timeout 30 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 $width 200' -m bars \
    -r 'setprintframes true' $args > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
wait_frames "$SANDBOX/glava.log" 2 \$glava && shoot "$SANDBOX/shot.png"
kill \$glava \$writer 2>/dev/null
wait
SH
    xvfb_run "$((width + 40))x300x24" bash "$SANDBOX/shot.sh"
    [ -f "$SANDBOX/shot.png" ] || { echo "glava drew no frames:"; cat "$SANDBOX/glava.log"; return 1; }
}

# lit_columns WIDTH: "FIRST_GAP LAST_GAP" of columns with any pixel brighter than black, or "none"
lit_columns() {
    python3 -I - "$SANDBOX/shot.png" "$1" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
w = int(sys.argv[2])
lit = [x for x in range(w) if any(sum(im.getpixel((x, y))) > 60 for y in range(0, 200, 2))]
print(f"{lit[0]} {w - 1 - lit[-1]}" if lit else "none")
PY
}

@test "full-width bars reach both window edges (upstream #215, #200)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    # 1920 / 2 is a whole number of default bar sections (5 px bar + 1 px gap), so only half a gap may remain
    capture_bars 1920 -r 'setopacity none' -r 'setbg 000000ff'
    run lit_columns 1920
    [[ $output != none ]] || { cat "$SANDBOX/glava.log"; return 1; }
    read -r left right <<< "$output"
    (( left <= 1 && right <= 1 )) || { echo "gaps: left $left px, right $right px"; return 1; }
}

@test "bars premultiplies alpha with native transparency: a transparent color stays dark (upstream #198)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    pipe_bars '#define COLOR vec4(1.0, 1.0, 1.0, 0.0)'
    # without a compositor the capture shows the window's stored colors: premultiplied, transparent white is black
    capture_bars 640 -r 'setopacity native' -r 'setbg 00000000'
    run lit_columns 640
    [ "$output" = none ] || { echo "lit columns (gaps $output): transparent white was drawn"; return 1; }
}

# idle_run SECONDS SCHEDULE GLAVA_ARGS...: run glava verbose for SECONDS with FIFO audio written by SCHEDULE,
# a python list of (seconds, "silence" | "noise" | "left") phases ("left": noise in the left channel only);
# output in $output
idle_run() {
    local secs=$1 schedule=$2
    shift 2
    cat > "$SANDBOX/idle.sh" <<SH
timeout $((secs + 2)) python3 -I -c '
import os, random, time
fd = os.open("$SANDBOX/audio.fifo", os.O_WRONLY)
for length, kind in $schedule:
    end = time.time() + length
    while time.time() < end:
        if kind == "noise":
            data = bytes(random.getrandbits(8) for _ in range(4096))
        elif kind == "left":  # s16 stereo frames: noise in the left sample, silence in the right
            data = b"".join(bytes((random.getrandbits(8), random.getrandbits(8), 0, 0)) for _ in range(1024))
        else:
            data = bytes(4096)
        try:
            os.write(fd, data)
        except BrokenPipeError:
            raise SystemExit
        time.sleep(0.02)
' &
timeout $secs "\$@"
wait
SH
    run on_display bash "$SANDBOX/idle.sh" "$GLAVA" -v "${AUDIO[@]}" -r 'setgeometry 0 0 200 150' \
        -r 'setprintframes true' "$@"
}

# Frames are counted only when rendered: at most one FPS report (the second in progress) between the pause
# and the resume (or the end)
assert_no_frames_while_paused() {
    local n
    n=$(awk '/rendering paused/ { p = 1; next } /input resumed/ { exit } p && /^FPS:/ { n++ } END { print n + 0 }' <<< "$output")
    (( n <= 1 )) || { echo "$n FPS reports while paused: $output"; return 1; }
}

@test "silent input pauses rendering after setidle seconds, and sound resumes it" {
    idle_run 6 '[(2.5, "silence"), (1.5, "noise"), (2, "silence")]' -r 'setidle 1'
    [[ $output != *"compilation failed"* ]] || { echo "$output"; return 1; }
    [[ $output == *"rendering paused"* ]] || { echo "$output"; return 1; }
    [[ $output == *"input resumed"* ]] || { echo "$output"; return 1; }
    assert_no_frames_while_paused
}

@test "setidle 0 never pauses rendering" {
    idle_run 3 '[(4, "silence")]' -r 'setidle 0'
    [[ $output == *"FPS:"* ]] || { echo "$output"; return 1; }
    [[ $output != *"rendering paused"* ]] || { echo "$output"; return 1; }
}

@test "--pipe with a closed stdin still pauses on silence" {
    idle_run 4 '[(5, "silence")]' -r 'setidle 0.5' -m bars --pipe=fg < /dev/null
    [[ $output == *"rendering paused"* ]] || { echo "$output"; return 1; }
    assert_no_frames_while_paused
}

# pipe_module: a user module "pipe2" whose second stage fills the window with the --pipe binding fg (black by default)
pipe_module() {
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/pipe2"
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(0.0, 0.0, 0.0, 1.0); }\n' > "$USERDIR/pipe2/1.frag"
    printf 'out vec4 fragColor;\nvoid main() { fragColor = (@fg:#000000); }\n' > "$USERDIR/pipe2/2.frag"
}

# need_shots [TOOL...]: skip the test unless screenshots can be taken and read (xwd, ImageMagick, python3 PIL) and
# each TOOL is installed. A test calls it itself before `run HELPER`: a skip inside `run` only ends run's subshell,
# and the test goes on with no output
need_shots() {
    local t
    for t in xwd convert "$@"; do command -v "$t" >/dev/null || skip "needs xwd, ImageMagick${*:+, $*} and python3 PIL"; done
    python3 -c 'import PIL' 2>/dev/null || skip "needs xwd, ImageMagick${*:+, $*} and python3 PIL"
}

# pipe_brightness INPUT: run pipe2 with $PIPE_ARGS (default --pipe=bg --pipe=fg) on Xvfb, write INPUT to its stdin in one write
# once it draws, screenshot two frame reports (seconds) later and print the window's mean brightness (0-255)
pipe_brightness() {
    need_shots
    mkfifo "$SANDBOX/stdin.fifo"
    printf '%s' "$1" > "$SANDBOX/input"
    cat > "$SANDBOX/pipe.sh" <<SH
GLAVA_WM_WAIT=0 timeout 30 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setidle 0' \
    -r 'setprintframes true' -m pipe2 ${PIPE_ARGS:---pipe=bg --pipe=fg} < "$SANDBOX/stdin.fifo" > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
exec 5> "$SANDBOX/stdin.fifo" # the writer stays open until the screenshot
. "$SRCDIR/tests/shoot.bash"
if wait_frames "$SANDBOX/glava.log" 1 \$glava; then
    python3 -I -c 'import os, sys; os.write(1, open(sys.argv[1], "rb").read())' "$SANDBOX/input" >&5
    wait_frames "$SANDBOX/glava.log" \$((\$(grep -c 'FPS: ' "$SANDBOX/glava.log") + 2)) \$glava && shoot "$SANDBOX/shot.png"
fi
exec 5>&-
kill \$glava 2>/dev/null
wait
SH
    # quiet: ImageMagick 7 warns that convert is deprecated, and callers read this function's output
    xvfb_run 320x240x24 bash "$SANDBOX/pipe.sh" > /dev/null 2>&1
    [ -f "$SANDBOX/shot.png" ] || { cat "$SANDBOX/glava.log"; return 1; }
    python3 -I - "$SANDBOX/shot.png" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("L").crop((10, 10, 190, 140))
print(sum(im.tobytes()) // (im.width * im.height))
PY
}

@test "--pipe parses every line of one write, not only the first" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    run pipe_brightness $'bg = #000000\nfg = #ffffff\n'
    (( output > 200 )) || { echo "brightness $output; glava: $(cat "$SANDBOX/glava.log")"; return 1; }
}

@test "--pipe values reach every shader stage, not only the first" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    run pipe_brightness $'fg = #ffffff\n'
    (( output > 200 )) || { echo "brightness $output; glava: $(cat "$SANDBOX/glava.log")"; return 1; }
}

@test "--pipe=background sets the background color, and only for vec4" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    # the last stage leaves the window transparent, as the stock modules do where they draw nothing (they write
    # transparent black rather than discard), so the background shows only when the stage is drawn over it
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(0.0); }\n' > "$USERDIR/pipe2/2.frag"
    PIPE_ARGS="--pipe=background --pipe=fg" run pipe_brightness $'background = #ffffff\n'
    (( output > 200 )) || { echo "white: brightness $output; glava: $(cat "$SANDBOX/glava.log")"; return 1; }
    command rm -f "$SANDBOX/stdin.fifo" "$SANDBOX/shot.png"
    PIPE_ARGS="--pipe=background --pipe=fg" run pipe_brightness $'fg = #ffffff\n'
    (( output < 50 )) || { echo "fg only: brightness $output"; return 1; }
    run "$GLAVA" --pipe=background:float
    [ "$status" -eq 2 ] && [[ $output == *"sets the background color, a vec4, not float"* ]] \
        || { echo "$status: $output"; return 1; }
}

@test "--pipe ignores a line longer than its buffer, with a warning" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    run pipe_brightness "fg = #$(printf 'f%.0s' {1..5000})"$'\n'
    grep -q "longer than 4095 characters, ignored" "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    # the cut line is not applied (its first characters were once)
    (( output < 50 )) || { echo "brightness $output"; return 1; }
}

@test "--pipe selects a binding by its whole name, not a prefix" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    PIPE_ARGS='--pipe=fg2 --pipe=fg' run pipe_brightness $'fg = #ffffff\n'
    (( output > 200 )) || { echo "brightness $output (fg went to fg2); glava: $(cat "$SANDBOX/glava.log")"; return 1; }
}

@test "--pipe: a line with only a value sets the binding _, not the first one" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    PIPE_ARGS='--pipe=fg' run pipe_brightness $'#ffffff\n'
    (( output < 50 )) || { echo "brightness $output: the value set fg"; return 1; }
    grep -q 'Variable name not bound: "_"' "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "setchannel right shows the right channel on both sides: left-only sound is silence" {
    idle_run 4 '[(5, "left")]' -r 'setidle 0.5' -r 'setchannel right'
    [[ $output == *"rendering paused"* ]] || { echo "$output"; return 1; }
}

@test "setchannel left and both keep left-only sound" {
    idle_run 3 '[(4, "left")]' -r 'setidle 0.5' -r 'setchannel left'
    [[ $output == *"FPS:"* && $output != *"rendering paused"* ]] || { echo "left: $output"; return 1; }
    idle_run 3 '[(4, "left")]' -r 'setidle 0.5' -r 'setchannel both'
    [[ $output == *"FPS:"* && $output != *"rendering paused"* ]] || { echo "both: $output"; return 1; }
}

@test "setchannel mono averages: left-only sound still plays" {
    idle_run 3 '[(4, "left")]' -r 'setidle 0.5' -r 'setchannel mono'
    [[ $output == *"FPS:"* && $output != *"rendering paused"* ]] || { echo "$output"; return 1; }
}

@test "setchannel rejects an unknown channel" {
    idle_run 2 '[(3, "silence")]' -r 'setchannel center'
    [[ $output == *"Invalid channel: 'center'"* ]] || { echo "$output"; return 1; }
}

@test "--check compiles the default config and exits 0 without a window manager wait" {
    # no GLAVA_WM_WAIT=0: --check opens no visible window, so it never waits for one
    SECONDS=0
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -r 'setopacity none'
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    (( SECONDS < 5 )) || { echo "took ${SECONDS}s"; return 1; }
    [[ $output != *"FPS"* && $output != *"compilation failed"* ]] || { echo "$output"; return 1; }
}

@test "--check reports every stage that fails to compile, then exits 2" {
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/broken"
    printf 'out vec4 fragColor;\nvoid main() {\n    fragColor = vec4(1.0) + nosuch;\n}\n' > "$USERDIR/broken/1.frag"
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec3(1.0); }\n' > "$USERDIR/broken/2.frag"
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m broken
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *"compilation failed for"*"1.frag"* ]] || { echo "$output"; return 1; }
    [[ $output == *"compilation failed for"*"2.frag"* ]] || { echo "$output"; return 1; }
    [[ $output == *"2 shaders failed to compile"* ]] || { echo "$output"; return 1; }
}

@test "the shipped modules' stages count up from 1.frag without a gap" {
    local m mods
    mods=$("$GLAVA" --list=modules | cut -f1 | grep -vx test)
    (( $(wc -w <<< "$mods") >= 6 )) || { echo "modules: $mods"; return 1; }
    for m in $mods; do
        run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m "$m" < /dev/null
        [[ $output != *"is not loaded: there is no"* ]] || { echo "$m: $output"; return 1; }
    done
}

@test "the shipped modules use no deprecated requests" {
    for m in $("$GLAVA" --list=modules | cut -f1 | grep -vx test); do
        run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m "$m"
        [ "$status" -eq 0 ] || { echo "$m: status $status: $output"; return 1; }
        [[ $output != *"deprecated"* ]] || { echo "$m: $output"; return 1; }
    done
}

@test "--print-window prints the mapped window's id once, and it names the window" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "inspects windows on its own Xvfb display"
    command -v xwd >/dev/null || skip "needs xwd"
    cat > "$SANDBOX/win.sh" <<SH
GLAVA_WM_WAIT=0 timeout 4 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' --print-window \
    > "$SANDBOX/out" 2> "$SANDBOX/err" &
for _ in \$(seq 100); do [ -s "$SANDBOX/out" ] && break; sleep 0.05; done
id=\$(head -n 1 "$SANDBOX/out")
if xwd -id "\$id" -silent > /dev/null 2>&1; then echo "xwd ok"; else echo "xwd failed for '\$id'"; fi
wait
SH
    run xvfb "" bash "$SANDBOX/win.sh"
    [[ $output == *"xwd ok"* ]] || { echo "$output"; cat "$SANDBOX/out" "$SANDBOX/err"; return 1; }
    # the first line of stdout, and only once (frame counts may follow with setprintframes)
    head -n 1 "$SANDBOX/out" | grep -qE '^0x[0-9a-f]+$' || { cat "$SANDBOX/out"; return 1; }
    run grep -cE '^0x[0-9a-f]+$' "$SANDBOX/out"
    [ "$output" = 1 ] || { cat "$SANDBOX/out"; return 1; }
}

@test "--status-fd=1 with --print-window: the events stay on stdout, beside the window id" {
    cat > "$SANDBOX/run.sh" <<SH
GLAVA_WM_WAIT=0 timeout 4 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' --print-window --status-fd=1 \
    > "$SANDBOX/out" 2> "$SANDBOX/err" || true
SH
    xvfb "" bash "$SANDBOX/run.sh"
    grep -q '^{"event":"ready"' "$SANDBOX/out" || { cat "$SANDBOX/out" "$SANDBOX/err"; return 1; }
    grep -qE '^0x[0-9a-f]+$' "$SANDBOX/out" || { cat "$SANDBOX/out"; return 1; }
    if grep '"event"' "$SANDBOX/err"; then return 1; fi
}

@test "--print-window keeps stdout to window ids: -v and setprintframes go to stderr, a reload prints the new id" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    cat > "$SANDBOX/win.sh" <<SH
GLAVA_WM_WAIT=0 "$GLAVA" -v -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setprintframes true' \
    --print-window > "$SANDBOX/out" 2> "$SANDBOX/err" &
pid=\$!
ids() { grep -cE '^0x[0-9a-f]+\$' "$SANDBOX/out"; }
for _ in \$(seq 200); do [ "\$(ids)" -ge 1 ] && grep -q "FPS:" "$SANDBOX/err" && break; sleep 0.05; done
kill -USR1 \$pid
for _ in \$(seq 200); do [ "\$(ids)" -ge 2 ] && break; sleep 0.05; done
sleep 0.3  # a frame count or two after the new id
kill -TERM \$pid
wait \$pid
echo "status \$?"
SH
    run xvfb "" bash "$SANDBOX/win.sh"
    [[ $output == *"status 0"* ]] || { echo "$output"; cat "$SANDBOX/err"; return 1; }
    # every line of stdout is an id: one per window, the first and the one after the reload
    run grep -cvE '^0x[0-9a-f]+$' "$SANDBOX/out"
    [ "$output" = 0 ] || { echo "other lines on stdout:"; cat "$SANDBOX/out"; return 1; }
    run grep -cE '^0x[0-9a-f]+$' "$SANDBOX/out"
    [ "$output" = 2 ] || { echo "$output ids:"; cat "$SANDBOX/out" "$SANDBOX/err"; return 1; }
    grep -q "Using backend" "$SANDBOX/err" && grep -q "FPS:" "$SANDBOX/err" || { cat "$SANDBOX/err"; return 1; }
}


# module_brightness MODULE ARGS...: render MODULE on Xvfb with ARGS, print the window's mean brightness (0-255);
# with BRIGHTNESS=max, the brightest pixel. The screenshot follows two frame reports, or with MB_WAIT=paused
# the idle pause (setidle shorter than the first report's second)
module_brightness() {
    need_shots
    local m=$1 args=
    shift
    (( $# == 0 )) || printf -v args '%q ' "$@" # with no arguments, %q makes '', an argument of its own
    cat > "$SANDBOX/mod.sh" <<SH
GLAVA_WM_WAIT=0 timeout 30 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setidle 0' \
    -v -r 'setprintframes true' -m $m $args > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
if [ "${MB_WAIT:-frames}" = paused ]; then
    wait_log "$SANDBOX/glava.log" "rendering paused" \$glava && sleep 0.3 && shoot "$SANDBOX/shot.png"
else
    wait_frames "$SANDBOX/glava.log" 2 \$glava && shoot "$SANDBOX/shot.png"
fi
kill \$glava 2>/dev/null
wait
SH
    xvfb_run 320x240x24 bash "$SANDBOX/mod.sh" > /dev/null 2>&1
    [ -f "$SANDBOX/shot.png" ] || { cat "$SANDBOX/glava.log"; return 1; }
    python3 -I - "$SANDBOX/shot.png" "${BRIGHTNESS:-mean}" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("L").crop((10, 10, 190, 140))
px = im.tobytes()
print(max(px) if sys.argv[2] == "max" else sum(px) // len(px))
PY
}

# define_module: a user module "defmod" filling the window with FILL, defined black in an included settings file
define_module() {
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/defmod"
    printf '#define FILL #000000\n' > "$USERDIR/defmod/settings.glsl"
    printf '#include "settings.glsl"\nout vec4 fragColor;\nvoid main() { fragColor = FILL; }\n' > "$USERDIR/defmod/1.frag"
}

@test "--define replaces a module setting, in an included file, and its value is parsed like the shader's" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    define_module
    run module_brightness defmod
    (( output < 30 )) || { echo "without --define: brightness $output"; return 1; }
    grep -q "compilation failed" "$SANDBOX/glava.log" && { echo "without --define:"; cat "$SANDBOX/glava.log"; return 1; }
    run module_brightness defmod -D 'FILL=#ffffff'
    (( output > 200 )) || { echo "with --define: brightness $output; $(cat "$SANDBOX/glava.log")"; return 1; }
    grep -q "Warning: --define" "$SANDBOX/glava.log" && { cat "$SANDBOX/glava.log"; return 1; }
    true
}

@test "--define of a name nothing defines warns, a bad name is an error" {
    define_module
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m defmod -D 'NOSUCH=1'
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *"--define NOSUCH: the module and its settings have no #define NOSUCH"* ]] || { echo "$output"; return 1; }
    run "$GLAVA" -D '1X=1' --check
    [ "$status" -eq 2 ] && [[ $output == *"NAME an identifier"* ]] || { echo "$status: $output"; return 1; }
    # a repeated name takes its last value (here one that cannot compile), without a warning for the first
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m defmod -D 'FILL=#ffffff' -D 'FILL=vec4('
    [ "$status" -eq 2 ] && [[ $output != *"Warning: --define"* ]] || { echo "repeat: $status: $output"; return 1; }
    run "$GLAVA" -D 'NOEQUALS' --check
    [ "$status" -eq 2 ] && [[ $output == *"NAME an identifier"* ]] || { echo "$status: $output"; return 1; }
}

@test "a setting with a word its module does not know is warned about once, and fails --check --strict" {
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m radial -D COLOR_MODE=RAINBOW -D CENTER=orb
    [ "$status" -eq 0 ] || { echo "$status: $output"; return 1; }
    [ "$(grep -c 'setting COLOR_MODE: unknown word RAINBOW, which acts as 0;' <<< "$output")" -eq 1 ] || { echo "$output"; return 1; }
    [[ $output == *"setting CENTER: unknown word orb, which acts as 0 (did you mean ORB?)"* ]] || { echo "$output"; return 1; }
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check --strict -m radial -D COLOR_MODE=RAINBOW -D CENTER=orb
    [ "$status" -eq 2 ] || { echo "$status: $output"; return 1; }
    [[ $output == *"Error: 2 settings with an unknown word (--strict)"* ]] || { echo "$output"; return 1; }
    # every module as installed knows its own words
    local m
    for m in bars circle graph halo radial vu waterfall wave; do
        run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check --strict -m $m
        [ "$status" -eq 0 ] || { echo "$m: $output"; return 1; }
        [[ $output != *"unknown word"* ]] || { echo "$m: $output"; return 1; }
    done
}

@test "--check --strict fails on a --define that matches nothing; --strict needs --check" {
    define_module
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check --strict -m defmod -D 'NOSUCH=1' -D 'NOTHING=2' -D 'FILL=#ffffff'
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *"--define NOSUCH: the module and its settings have no #define NOSUCH"* ]] || { echo "$output"; return 1; }
    [[ $output == *"Error: 2 --defines matched no #define (--strict)"* ]] || { echo "$output"; return 1; }
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check --strict -m defmod -D 'FILL=#ffffff'
    [ "$status" -eq 0 ] || { echo "matching define: status $status: $output"; return 1; }
    run "$GLAVA" --strict -m defmod
    [ "$status" -eq 2 ] && [[ $output == *"--strict only applies to --check"* ]] || { echo "$status: $output"; return 1; }
}

@test "--check names the stage file of a link failure, and warns of no swap control never" {
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/unlinked"
    # compiles, but declares a function it never defines: only linking fails
    printf 'out vec4 fragColor;\nvec4 nosuch();\nvoid main() { fragColor = nosuch(); }\n' > "$USERDIR/unlinked/1.frag"
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m unlinked
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *"Shader linking failed for '"*"unlinked/1.frag'"* ]] || { echo "$output"; return 1; }
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check
    [ "$status" -eq 0 ] && [[ $output != *"swap control"* ]] || { echo "status $status: $output"; return 1; }
}

@test "--define keeps line numbers: an error after a replaced continued #define points at its own line" {
    define_module
    # a definition continued over two lines; --define replaces both (this one alone would not compile)
    printf '#define FILL \\\n    #000000\n' > "$USERDIR/defmod/settings.glsl"
    printf '#include "settings.glsl"\nout vec4 fragColor;\nvoid main() { fragColor = FILL; }\nvoid broken() { nosuch(); }\n' \
        > "$USERDIR/defmod/1.frag"
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m defmod -D 'FILL=#ffffff'
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    # drivers write the line as "1.frag":4(17) (Mesa), 0(4) or 1.frag:4: (others)
    [[ $output == *'1.frag":4('* || $output == *"(4)"* || $output == *"1.frag:4:"* ]] || { echo "$output"; return 1; }
}

@test "an unpiped @name:default that ends its line keeps the line numbers after it" {
    define_module
    # three of them: each counted its newline twice, so the error on line 6 was reported on line 9
    printf '#define A @x:vec4(1.0)\n#define B @y:#ffffff\n#define C @z:0.5\nout vec4 fragColor;\nvoid main() { fragColor = A; }\n#expand nosuch nosuch\n' \
        > "$USERDIR/defmod/1.frag"
    # with --pipe=other the bindings are parsed, and unpiped
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m defmod --pipe=other < /dev/null
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *'1.frag:6] #expand'* ]] || { echo "$output"; return 1; }
}

@test "--config-dir loads modules and settings from that directory" {
    local dir=$SANDBOX/elsewhere
    mkdir -p "$dir/dirmod"
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(1.0); }\n' > "$dir/dirmod/1.frag"
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check --config-dir "$dir" -m dirmod
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m dirmod
    [ "$status" -eq 2 ] && [[ $output == *"no module 'dirmod'"* ]] || { echo "without: $status: $output"; return 1; }
}

@test "setlatency sets the capture fragment the sound server sees (PipeWire)" {
    command -v pw-dump >/dev/null && pw-dump >/dev/null 2>&1 || skip "needs a running PipeWire (pw-dump)"
    local ms quantum
    for ms in 0 30; do
        cat > "$SANDBOX/lat.sh" <<SH
GLAVA_WM_WAIT=0 timeout 4 "$GLAVA" -r 'setlatency $ms' -r 'setsamplerate 22050' -r 'setgeometry 0 0 100 80' > /dev/null 2>&1 &
sleep 2.5
pid=\$(pgrep -P \$! | head -n 1)  # glava, the child of timeout
pw-dump | python3 -I -c '
import json, sys
for o in json.load(sys.stdin):
    p = o.get("info", {}).get("props") or {}
    if str(p.get("application.process.id")) == sys.argv[1] and o.get("type", "").endswith("Node"):
        print(p.get("node.latency"))
' "\$pid"
wait
SH
        quantum=$(xvfb "" bash "$SANDBOX/lat.sh" | head -n 1)
        # 0: one 1024-byte read of stereo floats (128 frames); 30: 30 ms at 22050 Hz (661 frames)
        case $ms in
            0)  [ "$quantum" = 128/22050 ] || { echo "setlatency 0: '$quantum'"; return 1; } ;;
            30) [ "$quantum" = 661/22050 ] || { echo "setlatency 30: '$quantum'"; return 1; } ;;
        esac
    done
}

@test "setlatency rejects a value out of range" {
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -r 'setlatency 5000'
    [ "$status" -eq 2 ] && [[ $output == *"Invalid latency: 5000 ms"* ]] || { echo "$status: $output"; return 1; }
}

@test "setidlehide clears the window while the input is silent (upstream #177)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    # circle draws its ring even on silence (made small and white to fit and stand out); an opaque black
    # background makes the capture exact
    local ring=(-D 'C_RADIUS=40' -D 'OUTLINE=#ffffff' -r 'setopacity none' -r 'setbg 000000ff' -r 'setidle 0.5')
    BRIGHTNESS=max MB_WAIT=paused run module_brightness circle "${ring[@]}"
    (( output > 60 )) || { echo "without setidlehide: max brightness $output"; return 1; }
    BRIGHTNESS=max MB_WAIT=paused run module_brightness circle "${ring[@]}" -r 'setidlehide true'
    (( output < 10 )) || { echo "with setidlehide: max brightness $output"; return 1; }
}

@test "a user directory with only an rc.glsl takes the rest (module configs, util/) from the defaults" {
    # before 1.15.0 every : include had to be in the user directory, so this needed --copy-config
    echo '#request mod bars' > "$USERDIR/rc.glsl"
    run xvfb "" timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "$status: $output"; return 1; }
    # a module config in the user directory still wins over the default one
    printf '#define BAR_WIDTH (\n' > "$USERDIR/bars.glsl"
    run xvfb "" timeout 30 "$GLAVA" "${AUDIO[@]}" --check
    [ "$status" -eq 2 ] || { echo "user bars.glsl ignored: $status: $output"; return 1; }
}

@test "setreference scales module sizes in PX() to the window's height" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    # circle's ring has a radius of PX(128): outside the 150-pixel-high capture in pixels, but
    # 128 * 150 / 480 = 40 with a reference height of 480
    local ring=(-D 'OUTLINE=#ffffff' -r 'setopacity none' -r 'setbg 000000ff' -r 'setidle 0')
    BRIGHTNESS=max run module_brightness circle "${ring[@]}"
    (( output < 10 )) || { echo "without a reference: max brightness $output"; return 1; }
    BRIGHTNESS=max run module_brightness circle "${ring[@]}" -r 'setreference 480'
    (( output > 60 )) || { echo "setreference 480: max brightness $output"; return 1; }
}

@test "setreference rejects a negative height" {
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -r 'setreference -1'
    [ "$status" -eq 2 ] && [[ $output == *"Invalid reference height: -1"* ]] || { echo "$status: $output"; return 1; }
}

@test "audio sizes are range checked instead of crashing (setsamplesize, setbufsize, ...)" {
    # each was a segfault, a division by zero or a busy loop once audio flowed; all cases share one
    # Xvfb display, since starting one per case made this test the slowest in the suite
    cat > "$SANDBOX/cases" <<'REQ'
setsamplesize 65536|2|Invalid sample size: 65536 bytes is 16384 frames, more than setbufsize (4096)
setbufsize 128|2|more than setbufsize (128)
setsamplesize 0|2|Invalid sample size: 0
setsamplesize 1022|2|Invalid sample size: 1022
setsamplerate 0|2|Invalid sample rate: 0
setavgframes 0|2|Invalid averaging frames: 0
setavgframes 17|2|Invalid averaging frames: 17 (1 to 16)
setsmoothratio 0|2|Invalid smooth ratio: 0 (1 or more)
setsmoothratio 0.5|2|Invalid smooth ratio: 0.5
setsmoothratio nan|2|Invalid smooth ratio: nan
setbufscale 0|2|Invalid buffer scale: 0
setbufsize 1024' -r 'setsamplesize 4096|0|
REQ
    cat > "$SANDBOX/cases.sh" <<'SH'
while IFS='|' read -r req want_status want; do
    # 60 s: a loaded CI runner once took longer than 20 for one of these
    out=$(eval "timeout 60 \"\$GLAVA\" -a fifo -r \"setsource \$SANDBOX/audio.fifo\" --check -r '$req'" 2>&1)
    st=$?
    if [ "$st" -ne "$want_status" ] || [[ $out != *"$want"* ]]; then echo "FAILED $req: status $st: $out"; fi
done < "$SANDBOX/cases"
echo done
SH
    GLAVA_WM_WAIT=0 SANDBOX=$SANDBOX GLAVA=$GLAVA run xvfb "" bash "$SANDBOX/cases.sh"
    [[ $output == *done* && $output != *FAILED* ]] || { echo "$output"; return 1; }
}

@test "a directory where a shader source belongs is an error, not a segfault (#include, rc.glsl, -e)" {
    local conf=$SANDBOX/dirconf
    mkdir -p "$conf/sub" "$SANDBOX/dirconf2/rc.glsl"
    printf '#include "sub"\n' > "$conf/rc.glsl"
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check --config-dir="$conf"
    [ "$status" -eq 2 ] && [[ $output == *"#include directive '$conf/sub': Is a directory"* ]] || { echo "include: $status: $output"; return 1; }
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check --config-dir="$SANDBOX/dirconf2"
    [ "$status" -eq 2 ] && [[ $output == *"Failed to load entry '$SANDBOX/dirconf2/rc.glsl': Is a directory"* ]] || { echo "rc.glsl: $status: $output"; return 1; }
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check --config-dir="$conf" -e sub
    [ "$status" -eq 2 ] && [[ $output == *"Failed to load entry '$conf/sub': Is a directory"* ]] || { echo "-e: $status: $output"; return 1; }
    # an empty file maps to nothing, which mmap refuses
    : > "$conf/empty.glsl"
    printf '#include "empty.glsl"\n#request mod bars\n' > "$conf/rc.glsl"
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check --config-dir="$conf"
    [ "$status" -eq 0 ] || { echo "empty include: $status: $output"; return 1; }
}

@test "--pipe: a writer that keeps the pipe full does not stop frames from drawing" {
    # each frame reads at most once; parsing until the pipe was empty never ended with `yes`
    render --pipe=fg < <(yes 'fg = #ffffff')
    assert_rendered
}

# signal_run WM_WAIT SECONDS SIGNAL...: start glava on its own Xvfb display, send each SIGNAL after
# SECONDS, and print its exit status and how long it took to exit after the last signal
signal_run() {
    local wait=$1 delay=$2
    shift 2
    xvfb "" bash -c '
        glava=$3 sandbox=$4
        GLAVA_WM_WAIT=$1 "$glava" -a fifo -r "setsource $sandbox/audio.fifo" -r "setgeometry 0 0 200 150" \
            > "$sandbox/sig.out" 2> "$sandbox/sig.err" &
        pid=$!
        for s in "${@:5}"; do sleep "$2"; kill -"$s" $pid; done
        t0=$(date +%s%N)
        for i in $(seq 100); do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
        kill -0 $pid 2>/dev/null && { kill -KILL $pid; echo "still running 10 s after the last signal"; }
        wait $pid
        echo "status $? after $(( ($(date +%s%N) - t0) / 1000000 )) ms"' _ "$wait" "$delay" "$GLAVA" "$SANDBOX" "$@"
}

@test "SIGTERM while waiting for a window manager ends glava (it was lost before the renderer existed)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display (no window manager)"
    run signal_run 6 1 TERM
    [[ $output =~ status\ 0\ after\ ([0-9]+)\ ms ]] && (( BASH_REMATCH[1] < 3000 )) || { echo "$output"; cat "$SANDBOX/sig.err"; return 1; }
    [[ $(cat "$SANDBOX/sig.err") == *"Interrupt received, closing..."* ]] || { cat "$SANDBOX/sig.err"; return 1; }
    [[ $(cat "$SANDBOX/sig.err") != *"no EWMH window manager after"* ]] || { cat "$SANDBOX/sig.err"; return 1; }
    [ ! -s "$SANDBOX/sig.out" ] || { echo "stdout: $(cat "$SANDBOX/sig.out")"; return 1; }
}

@test "SIGUSR1 reloads a running glava and SIGTERM then ends it" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    run signal_run 0 2 USR1 TERM
    [[ $output =~ status\ 0\ after\ ([0-9]+)\ ms ]] && (( BASH_REMATCH[1] < 3000 )) || { echo "$output"; cat "$SANDBOX/sig.err"; return 1; }
    [[ $(cat "$SANDBOX/sig.err") == *"User signal received, reloading..."*"Interrupt received, closing..."* ]] || { cat "$SANDBOX/sig.err"; return 1; }
}

@test "--pipe: a value that does not parse whole is rejected, not set from stale or partial parts" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    # each fg line is bad (#rgb is a color since 1.38.0, #rgba is not); before, "red" and "1,1" set fg from what
    # bg = 1,1,1,1 left behind (white)
    run pipe_brightness $'bg = 1,1,1,1\nfg = red\nfg = 1,1\nfg = #ffff\nfg = 0.5,abc,1,1\nfg = 1,1,1,1,1\n'
    (( output < 50 )) || { echo "brightness $output; glava: $(cat "$SANDBOX/glava.log")"; return 1; }
    run grep -c '^Bad vec4 value for "fg", ignored' "$SANDBOX/glava.log"
    [ "$output" = 5 ] || { echo "$output rejections:"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe: CRLF line ends and tabs around = are accepted" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    run pipe_brightness $'bg = #000000\r\nfg\t=\t#ffffff\r\n'
    (( output > 200 )) || { echo "brightness $output; glava: $(cat "$SANDBOX/glava.log")"; return 1; }
}

@test "reloads right after start, before or as the window appears, keep the X server connection" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display (it resets when its last client leaves)"
    # a reload closed GLava's last X connection; Xvfb then reset, and the new window's XOpenDisplay
    # failed (abort) about one run in five
    run signal_run 0 0.1 USR1 USR1 USR1 USR1 USR1 USR1 USR1 USR1 USR1 USR1 TERM
    [[ $output =~ status\ 0\ after ]] || { echo "$output"; cat "$SANDBOX/sig.err"; return 1; }
}

@test "a TERM delivered twice at once (timeout, systemd) ends glava normally, its output flushed" {
    # timeout(1) signals the child and then its process group: the second TERM used to kill glava
    # before stdout was flushed
    run on_display timeout 3 "$GLAVA" -v "${AUDIO[@]}" -r 'setgeometry 0 0 200 150' -r 'setprintframes true'
    [ "$status" -eq 124 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *"Using audio source"*"FPS:"* ]] || { echo "$output"; return 1; }
    run grep -c "Interrupt received, closing" <<< "$output"
    [ "$output" = 1 ] || { echo "$output messages"; return 1; }
}

@test "the time uniform counts seconds, not frames, and wraps at timecycle (0: never)" {
    # setprintframes shows the uniform in debug builds
    run on_display timeout 3.6 "$GLAVA" "${AUDIO[@]}" -r 'setgeometry 0 0 200 150' -r 'setprintframes true' \
        -r 'setframerate 20' -r 'setidle 0'
    [[ $output == *"time: "* ]] || skip "this build does not print the time uniform (release)"
    # at 20 FPS, frame counting gave 20, 40, ... (wrapping at 60)
    local t
    t=$(grep -o 'time: [0-9.]*' <<< "$output" | sed -n 2p | cut -d' ' -f2)
    python3 -c 'import sys; t = float(sys.argv[1]); sys.exit(0 if 1.5 < t < 2.5 else 1)' "$t" \
        || { echo "second report: time $t"; echo "$output"; return 1; }
    run on_display timeout 3.6 "$GLAVA" "${AUDIO[@]}" -r 'setgeometry 0 0 200 150' -r 'setprintframes true' \
        -r 'setidle 0' -r 'timecycle 1.5'
    t=$(grep -o 'time: [0-9.]*' <<< "$output" | sed -n 2p | cut -d' ' -f2)
    python3 -c 'import sys; t = float(sys.argv[1]); sys.exit(0 if 0.2 < t < 0.8 else 1)' "$t" \
        || { echo "wrapped at 1.5: time $t (about 2 - 1.5 expected)"; echo "$output"; return 1; }
    # timecycle 0 never wraps, as upstream (NCS_Spectrum_GLava asks for it)
    run on_display timeout 3.6 "$GLAVA" "${AUDIO[@]}" -r 'setgeometry 0 0 200 150' -r 'setprintframes true' \
        -r 'setidle 0' -r 'timecycle 0'
    t=$(grep -o 'time: [0-9.]*' <<< "$output" | sed -n 2p | cut -d' ' -f2)
    python3 -c 'import sys; t = float(sys.argv[1]); sys.exit(0 if 1.5 < t < 2.5 else 1)' "$t" \
        || { echo "timecycle 0: time $t (about 2 expected)"; echo "$output"; return 1; }
    run on_display timeout 20 "$GLAVA" "${AUDIO[@]}" --check -r 'timecycle -1'
    [ "$status" -eq 2 ] && [[ $output == *"Invalid time cycle: -1"* ]] || { echo "$status: $output"; return 1; }
}

@test "colors take #rgb, #rrggbb or #rrggbbaa; request integers are decimal, or hex with 0x" {
    local c
    for c in '#fff' '#3366b2' '#3366b2cc'; do
        run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m bars -D "COLOR=$c" < /dev/null
        [ "$status" -eq 0 ] || { echo "$c: $status: $output"; return 1; }
    done
    # a lone # was black, #12 a dark red
    for c in '#' '#12' '#12345'; do
        run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m bars -D "COLOR=$c" < /dev/null
        [ "$status" -eq 2 ] && [[ $output == *"Invalid color format '$c'"* ]] || { echo "$c: $status: $output"; return 1; }
    done
    # 010 was 8 (base 0), which setsamplesize takes; the pipe read it as 10
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m bars -r 'setsamplesize 010' < /dev/null
    [ "$status" -eq 2 ] && [[ $output == *"Invalid sample size: 10 "* ]] || { echo "$status: $output"; return 1; }
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m bars -r 'setsamplesize 0x10' < /dev/null
    [ "$status" -eq 0 ] || { echo "0x10: $status: $output"; return 1; }
}

@test "-e with a file no shader directory has names the file and the directories searched" {
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -e nope.glsl
    [ "$status" -eq 2 ] || { echo "$status: $output"; return 1; }
    [[ $output == *"No entry file 'nope.glsl' in any shader directory:"*shaders/glava* ]] || { echo "$output"; return 1; }
    [[ $output != *"No module was selected"* ]] || { echo "$output"; return 1; }
}

@test "-e with a full path loads that file, with modules and includes from the shader directories (upstream #224)" {
    mkdir -p "$SANDBOX/else where"
    printf '#include "beside.glsl"\n#request mod wave\n' > "$SANDBOX/else where/my.glsl"
    printf '#request setgeometry 0 0 123 45\n' > "$SANDBOX/else where/beside.glsl"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v -e "$SANDBOX/else where/my.glsl"
    [ "$status" -eq 0 ] || { echo "$status: $output"; return 1; }
    [[ $output == *"Loading module: 'wave'"* ]] || { echo "$output"; return 1; }
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -e "$SANDBOX/nope.glsl"
    [ "$status" -eq 2 ] || { echo "$status: $output"; return 1; }
    [[ $output == *"No entry file '$SANDBOX/nope.glsl'"* ]] || { echo "$output"; return 1; }
}

@test "--pipe #request: the title, gravity, the FFT's scale and cutoff and timecycle change at once, and a reload keeps them" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    local ids="xwininfo -root -tree | grep -F" now=$SANDBOX/now
    command_run '#request settitle "Now: Björk"' "SH:$ids 'Now: ' > '$now'" "SH:xprop -id \$(sed -n 's/.*\"window\":\"\([^\"]*\)\".*/\1/p' '$SANDBOX/status.jsonl' | tail -n 1) _NET_WM_NAME >> '$now'" \
        '#request setgravitystep 2' '#request setfftscale 12' '#request setfftcutoff 0.4' '#request timecycle 30' \
        '#request timecycle inf' '#request setfftscale nan' '#request timecycle -1' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c 'Now: ' "$now")" = 2 ] && grep -q '_NET_WM_NAME(UTF8_STRING) = "Now: Bj' "$now" || { cat "$now"; return 1; }
    [ "$(grep -c -- '--pipe: #request' "$SANDBOX/glava.log")" = 3 ] || { cat "$SANDBOX/glava.log"; return 1; }
    # the reload keeps the window, and its title
    grep -q "Keeping the window" "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    grep -q "Now: " "$SANDBOX/xwininfo" || { cat "$SANDBOX/xwininfo"; return 1; }
}

@test "--pipe #request setfftscale changes the running picture" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    need_shots
    local shot="xwd -silent -id \$(sed -n 's/.*\"window\":\"\([^\"]*\)\".*/\1/p' '$SANDBOX/status.jsonl' | tail -n 1) | convert xwd:- -format '%[fx:mean]\n' info: >> '$SANDBOX/means'"
    # a quiet 3 kHz tone in real time: the scale works on the upper frequencies
    timeout 60 python3 -I - "$SANDBOX/audio.fifo" 2> /dev/null 3>&- <<'PY' &
import math, struct, sys, time
f, n, start = open(sys.argv[1], "wb", 0), 0, time.monotonic()
while True:
    f.write(b"".join(struct.pack("<hh", v, v) for v in (int(300 * math.sin(6.2832 * 3000 * (n + i) / 22050)) for i in range(256))))
    n += 256
    time.sleep(max(0, start + n / 22050 - time.monotonic()))
PY
    local tone=$!
    command_run '#request setgravitystep 20' "SH:sleep 1; $shot" '#request setfftscale 100' "SH:$shot" '#request setfftscale 0' "SH:$shot"
    kill "$tone" 2> /dev/null || true # it ended with glava, its reader
    wait "$tone" 2> /dev/null || true
    [ "$(wc -l < "$SANDBOX/means")" = 3 ] || { cat "$SANDBOX/glava.log"; return 1; }
    python3 -I -c 'import sys; a, b, c = map(float, open(sys.argv[1])); assert b > a * 1.5 and c < a * 0.8, (a, b, c)' "$SANDBOX/means"
}

# with_wm "NAME [WINDOW]" CMD...: CMD on its own Xvfb display, where a window manager named NAME
# seems to run (tests/fake_wm.py; WINDOW makes its check property name that window instead)
with_wm() {
    local wm=$1
    shift
    cat > "$SANDBOX/with_wm.sh" <<'SH'
wm=$1; shift
exec 3> >(python3 "$SRCDIR/tests/fake_wm.py" $wm > "$SANDBOX/fake_wm.out")
for _ in $(seq 50); do grep -q ready "$SANDBOX/fake_wm.out" 2>/dev/null && break; sleep 0.1; done
grep -q ready "$SANDBOX/fake_wm.out" || { echo "fake_wm did not start"; exit 99; }
"$@"
SH
    SRCDIR=$SRCDIR SANDBOX=$SANDBOX GLAVA_WM_WAIT=0 xvfb "" bash "$SANDBOX/with_wm.sh" "$wm" "$@"
}

@test "desktop mode presets: env_<WM>.glsl and env_default.glsl come from the install path for a short --config-dir" {
    [ "$STANDALONE" = 1 ] || skip "the short relative --config-dir sits next to ../shaders/glava"
    command -v xvfb-run >/dev/null || skip "needs xvfb-run"
    # a config directory made by hand, without --copy-config: no env_*.glsl of its own
    mkdir u
    echo '#request mod bars' > u/rc.glsl
    run with_wm i3 timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v -d --config-dir u
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "i3: $status: $output"; return 1; }
    # a WM without presets: env_default.glsl, which u/ lacks, from the install path
    run with_wm nosuchwm timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v -d --config-dir u
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "nosuchwm: $status: $output"; return 1; }
    [[ $output == *'No presets for current desktop environment ("nosuchwm")'* ]] || { echo "$output"; return 1; }
}

@test "desktop mode presets: the window gets the states env_KWin.glsl adds" {
    command -v xprop >/dev/null || skip "needs xprop"
    cat > "$SANDBOX/states.sh" <<SH
"$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -d --print-window > "$SANDBOX/window" 2> "$SANDBOX/glava.log" &
pid=\$!
for _ in \$(seq 150); do grep -q '^0x' "$SANDBOX/window" && break; sleep 0.1; done
xprop -id "\$(head -n 1 "$SANDBOX/window")" _NET_WM_STATE _NET_WM_DESKTOP
kill \$pid; wait \$pid
SH
    run with_wm KWin timeout 40 bash "$SANDBOX/states.sh"
    # "pinned" is every desktop, 0xffffffff
    [[ $output == *_NET_WM_STATE_BELOW*_NET_WM_STATE_SKIP_TASKBAR*_NET_WM_STATE_SKIP_PAGER*4294967295* ]] \
        || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "GLAVA_BENCH stopped during the warmup reports no wall time or CPU (not the uptime)" {
    GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=100000 run on_display timeout 3 "$GLAVA" "${AUDIO[@]}" \
        -r 'setgeometry 0 0 200 150'
    local line
    line=$(grep '^GLAVA_BENCH ' <<< "$output") || { echo "no report: $output"; return 1; }
    [[ $line == *'"complete": false'* && $line == *'"wall_s": 0.000000'* && $line == *'"cpu_pct": 0.00'* ]] \
        || { echo "$line"; return 1; }
}

@test "a SIGUSR1 reload keeps the --pipe values sent before it" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    mkfifo "$SANDBOX/stdin.fifo"
    # fg is sent once, before the reload, and the writer stays open without sending again (as backdrop does)
    cat > "$SANDBOX/reload_pipe.sh" <<SH
# not under timeout(1): it dies on SIGUSR1 and would orphan glava
GLAVA_WM_WAIT=0 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setidle 0' \
    -r 'setprintframes true' -m pipe2 --pipe=fg < "$SANDBOX/stdin.fifo" > "$SANDBOX/glava.log" 2>&1 &
pid=\$!
exec 5> "$SANDBOX/stdin.fifo" # open, without sending again, until the end
. "$SRCDIR/tests/shoot.bash"
if wait_frames "$SANDBOX/glava.log" 1 \$pid; then
    printf 'fg = #ffffff\n' >&5
    wait_frames "$SANDBOX/glava.log" \$((\$(grep -c 'FPS: ' "$SANDBOX/glava.log") + 1)) \$pid
    kill -USR1 \$pid
    # frames from the reloaded renderer
    wait_frames "$SANDBOX/glava.log" \$((\$(grep -c 'FPS: ' "$SANDBOX/glava.log") + 2)) \$pid && shoot "$SANDBOX/shot.png"
fi
exec 5>&-
kill -TERM \$pid
for _ in \$(seq 50); do kill -0 \$pid 2>/dev/null || break; sleep 0.1; done
kill -KILL \$pid 2>/dev/null
wait \$pid
SH
    xvfb_run 320x240x24 bash "$SANDBOX/reload_pipe.sh" > /dev/null 2>&1
    [ -f "$SANDBOX/shot.png" ] || { cat "$SANDBOX/glava.log"; return 1; }
    grep -q "reloading" "$SANDBOX/glava.log" || { echo "no reload:"; cat "$SANDBOX/glava.log"; return 1; }
    run python3 -I - "$SANDBOX/shot.png" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("L").crop((10, 10, 190, 140))
print(sum(im.tobytes()) // (im.width * im.height))
PY
    (( output > 200 )) || { echo "brightness $output after the reload; glava: $(cat "$SANDBOX/glava.log")"; return 1; }
}

@test "a reload does not wait for a window manager again" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    # signalled directly, not through timeout(1), which dies on SIGUSR1
    cat > "$SANDBOX/wm_wait.sh" <<SH
GLAVA_WM_WAIT=1 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' > "$SANDBOX/glava.log" 2>&1 &
pid=\$!
sleep 3; kill -USR1 \$pid
sleep 3; kill -TERM \$pid
for _ in \$(seq 50); do kill -0 \$pid 2>/dev/null || break; sleep 0.1; done
kill -KILL \$pid 2>/dev/null
wait \$pid
SH
    xvfb "" bash "$SANDBOX/wm_wait.sh"
    grep -q "reloading" "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    run grep -c "no EWMH window manager after" "$SANDBOX/glava.log"
    [ "$output" = 1 ] || { echo "$output waits:"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe is read while setidlehide hides the window, so a steady writer never blocks" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    pipe_module
    mkfifo "$SANDBOX/stdin.fifo"
    # silence hides the window after half a second; then ~200 KB of lines, more than a pipe holds
    cat > "$SANDBOX/hide.sh" <<SH
GLAVA_WM_WAIT=0 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setidle 0.5' \\
    -r 'setidlehide true' -m pipe2 --pipe=fg < "$SANDBOX/stdin.fifo" > "$SANDBOX/glava.log" 2>&1 &
pid=\$!
timeout 15 python3 -I -c '
import sys, time
out = open(sys.argv[1], "w")
time.sleep(2)
start = time.monotonic()
for _ in range(15000):
    out.write("fg = #ffffff\n")
out.flush()
print("wrote in %.1f s" % (time.monotonic() - start))
' "$SANDBOX/stdin.fifo" || echo "writer blocked"
kill -TERM \$pid
for _ in \$(seq 50); do kill -0 \$pid 2>/dev/null || break; sleep 0.1; done
kill -KILL \$pid 2>/dev/null
wait \$pid
SH
    run xvfb "" bash "$SANDBOX/hide.sh"
    [[ $output == *"wrote in"* ]] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "libGL is loaded as libGL.so.1, which runtime packages ship (libGL.so is in -dev packages)" {
    # glibc's LD_DEBUG=libs names every library lookup
    LD_DEBUG=libs run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    local first
    first=$(grep -oE 'find library=libGL\.so[.0-9]*' <<< "$output" | head -1)
    [ -n "$first" ] || skip "no LD_DEBUG output (not glibc?)"
    [ "$first" = "find library=libGL.so.1" ] || { echo "first lookup: $first"; return 1; }
}

@test "a transform request outside a module is an error, not a crash" {
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -r 'transform audio_l fft'
    [ "$status" -eq 2 ] && [[ $output == *"Cannot transform 'audio_l' outside of a context"* ]] \
        || { echo "$status: $output"; return 1; }
}

@test "a WM check property naming a gone window (a crashed WM) is no WM, not a BadWindow exit" {
    [ "$STANDALONE" = 1 ] || skip "uses the source tree's presets"
    command -v xvfb-run >/dev/null || skip "needs xvfb-run"
    run with_wm "crashedwm 0x3ffff1" timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v -d
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "$status: $output"; return 1; }
    [[ $output != *BadWindow* ]] || { echo "$output"; return 1; }
}

@test "setopacity xroot with the window past the screen's edges copies what is on it, without BadMatch" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    local g
    for g in "500 300 300 300" "-100 -100 300 300"; do
        GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run on_display timeout -k 10 60 "$GLAVA" "${AUDIO[@]}" \
            -r 'setopacity xroot' -r "setgeometry $g"
        [ "$status" -eq 0 ] && [[ $output != *"X Error"* ]] || { echo "$g: $status: $output"; return 1; }
    done
}

@test "setopacity xroot where the server cannot see glava's shared memory falls back, without BadAccess" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    # glava in an IPC namespace of its own: its segment is not the server's to attach, as with Xvfb in a container
    # or a display forwarded over SSH, though the server has MIT-SHM
    unshare --user --ipc true 2>/dev/null || skip "no unprivileged user namespaces here (a container): unshare --user --ipc"
    GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run on_display timeout -k 10 60 unshare --user --ipc "$GLAVA" \
        "${AUDIO[@]}" -r 'setopacity xroot' -r 'setgeometry 0 0 200 150'
    [ "$status" -eq 0 ] && [[ $output != *"X Error"* ]] || { echo "$status: $output"; return 1; }
}

@test "setopacity xroot with a stale _XROOTPMAP_ID (its pixmap gone) copies the root, without BadDrawable" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    command -v "${CC:-cc}" >/dev/null || skip "needs a C compiler for the stale pixmap"
    # a wallpaper setter that exited and took its pixmap with it: the property names a pixmap that is gone
    cat > "$SANDBOX/stalepm.c" <<'C'
#include <stdio.h>
#include <unistd.h>
#include <X11/Xlib.h>
#include <X11/Xatom.h>
/* sets the property, then creates argv[1] and stays connected: Xvfb resets (and drops root's properties) when its
   last client leaves */
int main(int argc, char** argv) {
    Display* d = XOpenDisplay(NULL);
    if (!d || argc < 2) return 1;
    /* a pixmap ID nothing holds: the top of the server's own range (client 0 has the root and a few others; a
       client's freed ID would go to the next client, glava, with that client's range) */
    Pixmap p = 0x1ffffe;
    XChangeProperty(d, DefaultRootWindow(d), XInternAtom(d, "_XROOTPMAP_ID", False), XA_PIXMAP, 32,
                    PropModeReplace, (unsigned char*) &p, 1);
    XSync(d, False);
    FILE* f = fopen(argv[1], "w");
    if (f) fclose(f);
    sleep(120);
    return 0;
}
C
    "${CC:-cc}" -o "$SANDBOX/stalepm" "$SANDBOX/stalepm.c" -lX11 || return 1
    GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run on_display bash -c '
        "$1" "$2" & helper=$!
        for _ in $(seq 100); do [[ -e $2 ]] && break; sleep 0.1; done
        [[ -e $2 ]] || exit 99
        shift 2; "$@"; rc=$?; kill $helper; exit $rc' _ "$SANDBOX/stalepm" "$SANDBOX/stalepm.ready" timeout -k 10 60 "$GLAVA" "${AUDIO[@]}" -r 'setopacity xroot' -r 'setgeometry 0 0 200 150'
    [ "$status" -eq 0 ] && [[ $output != *"X Error"* ]] || { echo "$status: $output"; return 1; }
}

@test "a 1 MiB setsamplesize runs on a 512 KiB stack (the FIFO input's update buffer is on the heap)" {
    # the FIFO thread held one update (setsamplesize bytes) on its stack: past the stack's size (a thread inside
    # another program, or a low ulimit) that was a crash. 384 kHz makes an update 0.7 s; setbufscale 16 keeps
    # the texture at 16384
    GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run on_display bash -c 'ulimit -s 512 && exec "$@"' _ \
        timeout -k 10 60 "$GLAVA" "${AUDIO[@]}" -r 'setgeometry 0 0 200 150' -r 'setswap 0' -r 'setidle 0' \
        -r 'setsamplerate 384000' -r 'setbufsize 262144' -r 'setbufscale 16' -r 'setsamplesize 1048576'
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
}

@test "a wall clock step back does not stop frames (the frame limiter uses the monotonic clock)" {
    command -v "${CC:-cc}" >/dev/null || skip "needs a C compiler for the clock shim"
    # an LD_PRELOAD shim: CLOCK_REALTIME jumps back an hour 2 s in (NTP, resume, date -s)
    cat > "$SANDBOX/clockstep.c" <<'C'
#define _GNU_SOURCE
#include <dlfcn.h>
#include <time.h>
int clock_gettime(clockid_t id, struct timespec* tp) {
    static int (*real)(clockid_t, struct timespec*);
    static time_t start;
    if (!real) real = dlsym(RTLD_NEXT, "clock_gettime");
    int r = real(id, tp);
    if (id == CLOCK_REALTIME) {
        if (!start) start = tp->tv_sec;
        if (tp->tv_sec - start >= 2) tp->tv_sec -= 3600;
    }
    return r;
}
C
    "${CC:-cc}" -shared -fPIC -o "$SANDBOX/clockstep.so" "$SANDBOX/clockstep.c" -ldl
    LD_PRELOAD=$SANDBOX/clockstep.so run on_display timeout 6 "$GLAVA" "${AUDIO[@]}" -r 'setgeometry 0 0 200 150' \
        -r 'setprintframes true' -r 'setframerate 60' -r 'setidle 0'
    [[ $output == *"FPS: "* ]] || skip "this build does not print frames (release)"
    run grep -c "FPS: " <<< "$output"
    (( output >= 4 )) || { echo "$output FPS lines in 6 s"; return 1; }
}

@test "a display without GLX is reported as such, not as a version mismatch with garbage numbers" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    GLAVA_WM_WAIT=0 run xvfb "-extension GLX" timeout 30 "$GLAVA" "${AUDIO[@]}" --check
    [ "$status" -ne 0 ] && [[ $output == *"has no GLX extension"* ]] || { echo "$status: $output"; return 1; }
    [[ $output != *"version mismatch"* ]] || { echo "$output"; return 1; }
}

@test "--check goes on past a broken util shader: one failure, no stale GL error, no NUL in the log" {
    local conf=$SANDBOX/brokenutil
    mkdir -p "$conf"
    cp -r "$SRCDIR/shaders/glava/util" "$conf/"
    echo '#request mod bars' > "$conf/rc.glsl"
    printf 'out vec4 fragment;\nvoid main() { fragment = undefined_thing; }\n' > "$conf/util/smooth_pass.frag"
    on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check --config-dir "$conf" > "$SANDBOX/out" 2>&1 || true
    run cat "$SANDBOX/out"
    [[ $output == *"smooth_pass.frag"* && $output == *"1 shader failed to compile"* ]] || { echo "$output"; return 1; }
    [[ $output != *"while loading shader source"* ]] || { echo "$output"; return 1; }
    run grep -c -P '\x00' "$SANDBOX/out"
    [ "$output" = 0 ] || { echo "NUL bytes on $output lines"; return 1; }
}

@test "SIGUSR1 reloads do not pile up mappings of the window icon" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    # standalone builds read ../resources/glava.bmp from the working directory
    cd "$SRCDIR/glava"
    # the xvfb-run binary itself (not xvfb_run, nor helpers.bash's function): glava must be its own child for the
    # pgrep below; BATS_TEST_TIMEOUT bounds it, and it closes fd 3 itself
    GLAVA_WM_WAIT=0 command xvfb-run -a -s "-screen 0 320x240x24" "$GLAVA" "${AUDIO[@]}" -r 'setgeometry 0 0 200 150' \
        > "$SANDBOX/glava.log" 2>&1 3>&- &
    local runner=$! pid= _
    for _ in $(seq 100); do
        pid=$(pgrep -P "$runner" -x glava) && break
        sleep 0.1
    done
    [ -n "$pid" ] || { pkill -P "$runner"; wait "$runner"; echo "no glava started"; cat "$SANDBOX/glava.log"; return 1; }
    sleep 1 # its window (and icon) made
    for _ in 1 2 3 4 5; do
        kill -USR1 "$pid"
        sleep 0.5
    done
    local maps
    maps=$(grep -c glava.bmp "/proc/$pid/maps" || true) # 0 matches: grep exits 1
    pkill -TERM -P "$runner"
    wait "$runner" || true
    (( maps <= 1 )) || { echo "$maps mappings of glava.bmp after 5 reloads"; return 1; }
}

@test "a truncated window icon is refused, not read past its end" {
    # standalone builds read ../resources/glava.bmp and ../shaders from the working directory
    mkdir -p "$SANDBOX/tree/run" "$SANDBOX/tree/resources"
    ln -s "$SRCDIR/shaders" "$SANDBOX/tree/shaders"
    head -c 200 "$SRCDIR/resources/glava.bmp" > "$SANDBOX/tree/resources/glava.bmp"
    cd "$SANDBOX/tree/run"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check
    [ "$status" -eq 0 ] && [[ $output == *"failed to load icon"*"does not match the file"* ]] \
        || { echo "$status: $output"; return 1; }
}

@test "a set request given with -r wins over the same #request in the module's files (smooth_parameters.glsl)" {
    local conf=$SANDBOX/pin
    mkdir -p "$conf"
    echo '#request mod bars' > "$conf/rc.glsl"
    # an invalid value in the file: it fails unless -r's setting wins
    sed 's/^#request setavgframes .*/#request setavgframes 17/' "$SRCDIR/shaders/glava/smooth_parameters.glsl" \
        > "$conf/smooth_parameters.glsl"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v --config-dir "$conf"
    [ "$status" -ne 0 ] && [[ $output == *"Invalid averaging frames: 17"* ]] || { echo "$status: $output"; return 1; }
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v --config-dir "$conf" -r 'setavgframes 4'
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "$status: $output"; return 1; }
    # other requests are not pinned
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v --config-dir "$conf" -r 'setavgwindow false'
    [ "$status" -ne 0 ] && [[ $output == *"Invalid averaging frames: 17"* ]] || { echo "$status: $output"; return 1; }
}

@test "directives in a /* */ comment are commented out; the ones after it still run" {
    local conf=$SANDBOX/comment
    mkdir -p "$conf"
    printf '#request mod bars\n/*\n#request setbufsize 3\n  #request setsamplesize 3\n*/\n' > "$conf/rc.glsl"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v --config-dir "$conf"
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "$status: $output"; return 1; }
    # after the comment ends, a directive runs again (an invalid one, to see it)
    printf '#request setbufsize 3\n' >> "$conf/rc.glsl"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v --config-dir "$conf"
    [ "$status" -ne 0 ] && [[ $output == *"Invalid buffer size: 3"* ]] || { echo "$status: $output"; return 1; }
}

@test "an @ or : include does not move the rest of the file's includes to another directory" {
    local conf=$SANDBOX/inc
    mkdir -p "$conf"
    echo '#request mod bars' > "$conf/rc.glsl"
    cp -r "$SRCDIR/shaders/glava/bars" "$SRCDIR/shaders/glava/bars.glsl" "$conf/"
    echo '#define HELPER_VALUE 1' > "$conf/bars/helper.glsl"
    # a plain include after "@bars.glsl" is looked up next to 1.frag, not in the install path
    sed -i 's|^#include "@bars.glsl"$|#include "@bars.glsl"\n#include "helper.glsl"|' "$conf/bars/1.frag"
    grep -q '^#include "helper.glsl"' "$conf/bars/1.frag" || { echo "1.frag has no @bars.glsl include to follow"; return 1; }
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v --config-dir "$conf"
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "$status: $output"; return 1; }
}

@test "setfullscreencheck with an active window that is gone keeps drawing (its X errors are trapped)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "sets root properties on its own Xvfb display"
    command -v xprop >/dev/null || skip "needs xprop"
    cat > "$SANDBOX/fs.sh" <<SH
xprop -root -f _NET_ACTIVE_WINDOW 32x -set _NET_ACTIVE_WINDOW 0x3ffff1
GLAVA_WM_WAIT=0 timeout 5 "$GLAVA" ${AUDIO[*]@Q} -r 'setgeometry 0 0 200 150' -r 'setfullscreencheck true' \
    -r 'setprintframes true' -r 'setidle 0'
SH
    run xvfb "" bash "$SANDBOX/fs.sh"
    [[ $output == *"FPS: "* && $output != *"X Error"* ]] || { echo "$output"; return 1; }
}

@test "directive names match whole (#req is no #request), a lone # passes, and directive errors name their own line" {
    local conf=$SANDBOX/dir
    mkdir -p "$conf"
    printf '#request mod bars\n#\n#req setbufsize 3\n' > "$conf/rc.glsl"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v --config-dir "$conf"
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "$status: $output"; return 1; }
    printf '#request mod bars\n// line 2\n#request nosuchrequest\n' > "$conf/rc.glsl"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check --config-dir "$conf"
    [[ $output == *"rc.glsl:3] unknown request type 'nosuchrequest'"* ]] || { echo "$output"; return 1; }
}

@test "a module without 1.frag is an error; a stage past a gap is named in a warning" {
    local conf=$SANDBOX/stages
    mkdir -p "$conf/empty" "$conf/gap"
    cp "$SRCDIR/shaders/glava/bars.glsl" "$conf/empty.glsl"
    cp "$SRCDIR/shaders/glava/bars.glsl" "$conf/gap.glsl"
    cp "$SRCDIR/shaders/glava/bars/1.frag" "$SRCDIR/shaders/glava/bars/2.frag" "$conf/gap/"
    sed -i 's/:bars\.glsl/:gap.glsl/' "$conf/gap/1.frag"
    cp "$conf/gap/2.frag" "$conf/gap/4.frag"
    echo '#request mod empty' > "$conf/rc.glsl"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check --config-dir "$conf"
    [ "$status" -ne 0 ] && [[ $output == *"has no 1.frag"* ]] || { echo "$status: $output"; return 1; }
    echo '#request mod gap' > "$conf/rc.glsl"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -v --config-dir "$conf"
    [ "$status" -eq 0 ] && [[ $output == *"gap/4.frag' is not loaded: there is no 3.frag"* ]] \
        || { echo "$status: $output"; return 1; }
}

# module and arguments per --check run: each turns one #if branch of a module away from its default
CHECK_MATRIX=(
    "bars -D DIRECTION=1" "bars -D DISABLE_MONO=1" "bars -D FLIP=1" "bars -D INVERT=1" "bars -D MIRROR_YX=1"
    "bars -D BAR_OUTLINE_WIDTH=0"
    "radial -D BAR_OUTLINE_WIDTH=1" "radial -D INVERT=1"
    "circle -D C_FILL=1" "circle -D C_SMOOTH=0" "circle -D INVERT=1"
    "graph -D ANTI_ALIAS=1" "graph -D DIRECTION=-1" "graph -D DRAW_HIGHLIGHT=0" "graph -D DRAW_OUTLINE=1"
    "graph -D INVERT=1" "graph -D JOIN_CHANNELS=1" "graph -D JOIN_CHANNELS=1 -D DIRECTION=-1" "graph -D DISABLE_MONO=1 -r setmirror\ true"
    "graph -D DIRECTION=-1 -r setmirror\ true" "circle -D BASS_PULSE=20 -D CENTER_OFFSET_X=30"
    "wave -D CHANNEL=RIGHT" "wave -D CHANNEL=MIX" "wave -D MIRROR_YX=1"
    "vu -D STYLE=LEDS" "vu -D LAYOUT=SIDE" "vu -D LAYOUT=STACK -D STYLE=LEDS" "vu -D FLIP=1 -D STYLE=LEDS"
    "vu -D PEAK_NEEDLE=1" "vu -D DISABLE_MONO=1 -r setmirror\ true"
    "bars -D BLOOM=50 -D BLOOM_COLOR=#00ffff80" "vu -D BLOOM=50 -r setopacity\ none"
    "halo -D CENTER=ORB -D BEAT_RING=50" "halo -D CENTER=RIPPLES" "halo -D CENTER=WAVE" "halo -D CENTER=SCOPE -D INVERT=1"
    "halo -D CENTER=MIST" "halo -D CENTER=SPARKS" "halo -D CENTER=MINIBARS" "halo -D RING_AMPLIFY=100 -D BASS_SWELL=1" "halo -D PARTICLES=0"
    "radial -D PARTICLES=4 -D PARTICLE_SHAPE=STREAK" "radial -D SMOKE=50 -D BEAT_RING=50" "radial -D CENTER=WAVE"
    "radial -D CENTER=SCOPE -D INVERT=1" "radial -D CENTER=SPARKS" "radial -D CENTER=MINIBARS" "radial -D CENTER=MIST -r setopacity\\ none"
    "circle -D CENTER=WAVE" "circle -D CENTER=SPARKS" "circle -D CENTER=MIST -D BEAT_RING=50"
    "halo -D SMOKE=0" "halo -D BLOOM=0" "halo -D INVERT=1 -D COLOR_MODE=SPECTRUM" "halo -D PARTICLES=1 -D SECTORS=8"
    "waterfall -D FLIP=1 -D DIRECTION=1" "waterfall -D MIRROR_YX=1 -D CHANNEL=LEFT" "waterfall -D CHANNEL=RIGHT -D COLOR_MODE=CHANNELS"
    "waterfall -D BLOOM=50" "waterfall -D BLOOM=50 -r setopacity\\ none"
)

@test "every #if branch of the shipped modules compiles, and so do the request-selected paths" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    local m runs=("${CHECK_MATRIX[@]}")
    for m in $("$GLAVA" --list=modules | cut -f1 | grep -vx test); do
        runs+=("$m -r setaccelfft\ false -r setinterpolate\ true -r setsmoothpass\ false"
               "$m -r setopacity\ none -r setmirror\ true -r setchannel\ mono")
    done
    # one display for every run: a server start each would add a second per case
    {
        echo 'cd "$1"; shift; failed=0'
        for m in "${runs[@]}"; do
            printf 'out=$(GLAVA_WM_WAIT=0 timeout 20 "$@" --check -m %s 2>&1); rc=$?\n' "$m"
            printf '(( rc == 0 )) || { failed=1; printf "%%s: status %%s\\n%%s\\n" %q $rc "$out"; }\n' "$m"
        done
        echo 'exit $failed'
    } > "$SANDBOX/matrix.sh"
    run xvfb_run 640x480x24 bash "$SANDBOX/matrix.sh" "$SRCDIR/glava" "$GLAVA" "${AUDIO[@]}"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "--pipe sets a float binding whose default is a bare decimal (@level:0.25), which once broke the GLSL" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    # the binding ends the line here, so its default's '.' is outside any braces
    printf '#define LEVEL @level:0.25\nout vec4 fragColor;\nvoid main() { fragColor = vec4(vec3(LEVEL), 1.0); }\n' \
        > "$USERDIR/pipe2/2.frag"
    PIPE_ARGS=--pipe=level:float run pipe_brightness $'level = 1.0\n'
    (( output > 200 )) || { echo "piped: brightness $output; glava: $(cat "$SANDBOX/glava.log")"; return 1; }
    # not piped, the default applies (a piped binding reads 0 until its first value)
    rm -f "$SANDBOX/stdin.fifo" "$SANDBOX/shot.png" "$SANDBOX/glava.log" # pipe_brightness's files, for a second run
    PIPE_ARGS=--pipe=fg run pipe_brightness ''
    (( output > 40 && output < 100 )) || { echo "default: brightness $output; glava: $(cat "$SANDBOX/glava.log")"; return 1; }
}

@test "the shipped modules compile with every numeric setting piped (--pipe=NAME:float, names from --list=defines)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    local m names script=$SANDBOX/piped.sh total=0
    echo 'cd "$1"; shift; failed=0' > "$script"
    for m in $("$GLAVA" --list=modules | cut -f1 | grep -vx test); do
        # every @name: in a value, but the colors (fg, fg2, bg), which are vec4
        names=$("$GLAVA" --list=defines -m "$m" | cut -f2 | grep -o '@[a-z_][a-z0-9_]*:' | tr -d '@:' | grep -vx 'fg\|fg2\|bg' | sort -u)
        [ -n "$names" ] || { echo "$m: no numeric bindings in --list=defines"; return 1; }
        total=$((total + $(wc -l <<< "$names")))
        printf 'out=$(GLAVA_WM_WAIT=0 timeout 20 "$@" --check -m %s %s 2>&1 </dev/null); rc=$?\n' "$m" "$(sed 's/.*/--pipe=&:float/' <<< "$names" | tr '\n' ' ')" >> "$script"
        printf '(( rc == 0 )) || { failed=1; printf "%%s: status %%s\\n%%s\\n" %s $rc "$out"; }\n' "$m" >> "$script"
    done
    echo 'exit $failed' >> "$script"
    (( total >= 20 )) || { echo "only $total numeric bindings"; return 1; }
    run xvfb_run 640x480x24 bash "$script" "$SRCDIR/glava" "$GLAVA" "${AUDIO[@]}"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "a piped binding draws with its default until its first value arrives, then with the value" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    local again='rm -f "$SANDBOX/stdin.fifo" "$SANDBOX/shot.png" "$SANDBOX/glava.log"'
    # a float whose default ends its line
    printf '#define LEVEL @level:0.25\nout vec4 fragColor;\nvoid main() { fragColor = vec4(vec3(LEVEL), 1.0); }\n' \
        > "$USERDIR/pipe2/2.frag"
    PIPE_ARGS=--pipe=level:float run pipe_brightness ''
    (( output > 40 && output < 100 )) || { echo "float, no value: brightness $output; $(cat "$SANDBOX/glava.log")"; return 1; }
    # a hex color default that ends at the ';' (the color is still being read when the default ends)
    printf 'out vec4 fragColor;\nvoid main() { fragColor = @fg:#ffffff; }\n' > "$USERDIR/pipe2/2.frag"
    eval "$again"
    PIPE_ARGS=--pipe=fg run pipe_brightness ''
    (( output > 200 )) || { echo "color, no value: brightness $output; $(cat "$SANDBOX/glava.log")"; return 1; }
    eval "$again"
    PIPE_ARGS=--pipe=fg run pipe_brightness $'fg = #000000\n'
    (( output < 30 )) || { echo "color, piped black: brightness $output; $(cat "$SANDBOX/glava.log")"; return 1; }
    # a piped binding in a piped binding's default: the inner default (white) until a value
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(vec3(@level:(@amp:1.0)), 1.0); }\n' \
        > "$USERDIR/pipe2/2.frag"
    eval "$again"
    PIPE_ARGS='--pipe=level:float --pipe=amp:float' run pipe_brightness ''
    (( output > 200 )) || { echo "nested, no value: brightness $output; $(cat "$SANDBOX/glava.log")"; return 1; }
    # the outer binding's own value (the name ends at the first ':', not the inner binding's)
    eval "$again"
    PIPE_ARGS='--pipe=level:float --pipe=amp:float' run pipe_brightness $'level = 0.0\n'
    (( output < 30 )) || { echo "nested, outer value: brightness $output; $(cat "$SANDBOX/glava.log")"; return 1; }
}

@test "fg2 follows a piped fg until it has a value of its own (the modules' PALETTE @fg:..., @fg2:(@fg:...))" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    local again='rm -f "$SANDBOX/stdin.fifo" "$SANDBOX/shot.png" "$SANDBOX/glava.log"'
    # a quarter of the first color's red, three quarters of the second's
    printf 'out vec4 fragColor;\nvoid main() {\n    vec4 a = @fg:#000000;\n    vec4 b = @fg2:(@fg:#ffffff);\n    fragColor = vec4(vec3(a.r * 0.25 + b.r * 0.75), 1.0);\n}\n' \
        > "$USERDIR/pipe2/2.frag"
    PIPE_ARGS='--pipe=fg --pipe=fg2' run pipe_brightness ''
    (( output > 170 && output < 210 )) || { echo "no values: brightness $output; $(cat "$SANDBOX/glava.log")"; return 1; }
    eval "$again"
    PIPE_ARGS='--pipe=fg --pipe=fg2' run pipe_brightness $'fg = #ffffff\n'
    (( output > 240 )) || { echo "fg alone: brightness $output; $(cat "$SANDBOX/glava.log")"; return 1; }
    eval "$again"
    PIPE_ARGS='--pipe=fg --pipe=fg2' run pipe_brightness $'fg = #ffffff\nfg2 = #000000\n'
    (( output > 45 && output < 85 )) || { echo "fg and fg2: brightness $output; $(cat "$SANDBOX/glava.log")"; return 1; }
}

# status_events: run glava with --status-fd=7 to $SANDBOX/status.jsonl on Xvfb, a SIGUSR1 reload once it is ready,
# then SIGTERM once it is ready again; its exit status goes to $SANDBOX/status.rc
status_run() {
    cat > "$SANDBOX/status.sh" <<SH
GLAVA_WM_WAIT=0 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 10 20 200 150' --status-fd=7 \
    7> "$SANDBOX/status.jsonl" 2> "$SANDBOX/glava.log" &
pid=\$!
ready() { for _ in \$(seq 150); do (( \$(grep -c '"event":"ready"' "$SANDBOX/status.jsonl") >= \$1 )) && return; sleep 0.1; done; }
ready 1; kill -USR1 \$pid
ready 2; kill -TERM \$pid
wait \$pid; echo \$? > "$SANDBOX/status.rc"
SH
    xvfb_run 320x240x24 bash "$SANDBOX/status.sh" > /dev/null 2>&1
}

@test "--status-fd: ready with the window and its geometry, audio, reload, ready again, exit, as JSON lines" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    status_run
    [ "$(cat "$SANDBOX/status.rc")" = 0 ] || { cat "$SANDBOX/glava.log"; return 1; }
    run python3 -I - "$SANDBOX/status.jsonl" "$SANDBOX/audio.fifo" <<'PY'
import json, sys
events = [json.loads(line) for line in open(sys.argv[1])]   # every line is one JSON object
names = [e["event"] for e in events]
ready = [e for e in events if e["event"] == "ready"]
assert len(ready) == 2, names
for r in ready:
    assert r["window"].startswith("0x") and int(r["window"], 16) > 0, r
    assert (r["x"], r["y"], r["width"], r["height"]) == (10, 20, 200, 150), r
assert {"event": "audio", "state": "opened", "backend": "fifo", "source": sys.argv[2]} in events, events
assert names.index("reload") < names.index("ready", names.index("ready") + 1), names
assert events[-1] == {"event": "exit", "status": 0}, events[-1]
PY
    [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/status.jsonl"; return 1; }
}

@test "--status-fd: a key pressed in the window, with its modifiers" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command -v xdotool > /dev/null || skip "needs xdotool"
    cat > "$SANDBOX/keys.sh" <<SH
GLAVA_WM_WAIT=0 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' --status-fd=7 \
    7> "$SANDBOX/status.jsonl" 2> "$SANDBOX/glava.log" &
pid=\$!
for _ in \$(seq 150); do grep -q ready "$SANDBOX/status.jsonl" && break; sleep 0.1; done
w=\$(sed -n 's/.*"window":"\([^"]*\)".*/\1/p' "$SANDBOX/status.jsonl")
for k in h H ctrl+Left space; do xdotool key --window \$((w)) \$k 2>/dev/null; sleep 0.2; done
for _ in \$(seq 50); do grep -q space "$SANDBOX/status.jsonl" && break; sleep 0.1; done
kill -TERM \$pid; wait \$pid
SH
    xvfb_run 320x240x24 bash "$SANDBOX/keys.sh" > /dev/null 2>&1
    run grep '"event":"key"' "$SANDBOX/status.jsonl"
    [ "${lines[0]}" = '{"event":"key","key":"h","shift":0,"ctrl":0,"alt":0}' ] \
        && [ "${lines[1]}" = '{"event":"key","key":"H","shift":1,"ctrl":0,"alt":0}' ] \
        && [ "${lines[2]}" = '{"event":"key","key":"Left","shift":0,"ctrl":1,"alt":0}' ] \
        && [ "${lines[3]}" = '{"event":"key","key":"space","shift":0,"ctrl":0,"alt":0}' ] && [ "${#lines[@]}" = 4 ] \
        || { cat "$SANDBOX/status.jsonl"; return 1; }
}

@test "a shader's own #line with an unknown source number is a compile error, not a crash" {
    mkdir -p "$USERDIR/farline"
    printf 'out vec4 fragColor;\n#line 1 999999\nvoid main() { fragColor = nosuch; }\n' > "$USERDIR/farline/1.frag"
    render --check -m farline
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *"nosuch"* ]] || { echo "$output"; return 1; }
}

@test "setxwintype and addxwinstate: --check refuses a word no window manager knows, a run warns" {
    render --check -m bars -r 'setxwintype "nosuch"'
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *"setxwintype: unknown value 'nosuch'"* ]] || { echo "$output"; return 1; }
    render --check -m bars -r 'addxwinstate nosuch'
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    render -m bars -r 'addxwinstate nosuch'
    assert_rendered
    [[ $output == *"Warning: addxwinstate: unknown value 'nosuch'"* ]] || { echo "$output"; return 1; }
    # every documented word passes
    local w args=()
    for w in $("$GLAVA" --list=requests | awk -F'\t' '$1 == "addxwinstate" { print $3 }'); do args+=(-r "addxwinstate $w"); done
    [ "${#args[@]}" -ge 28 ]
    for w in $("$GLAVA" --list=requests | awk -F'\t' '$1 == "setxwintype" { print $3 }') '!-'; do args+=(-r "setxwintype $w"); done
    render --check -m bars "${args[@]}"
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
}

@test "--status-fd: errors with their file and line (a stage, an included file's #request), then exit 2" {
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/broken" "$USERDIR/inc"
    printf 'out vec4 fragColor;\nvoid main() {\n    fragColor = vec4(1.0) + nosuch;\n}\n' > "$USERDIR/broken/1.frag"
    printf '#include "bad.glsl"\nout vec4 fragColor;\nvoid main() { fragColor = vec4(1.0); }\n' > "$USERDIR/inc/1.frag"
    printf '\n#request nosuchrequest 1\n' > "$USERDIR/inc/bad.glsl"
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m broken --status-fd=7 7> "$SANDBOX/shader.jsonl"
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" --check -m inc --status-fd=7 7> "$SANDBOX/config.jsonl"
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    run xvfb "" timeout 20 "$GLAVA" "${AUDIO[@]}" -r 'setbufsize 3' --status-fd=7 7> "$SANDBOX/request.jsonl"
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    run python3 -I - "$SANDBOX" "$(cd "$USERDIR" && pwd -P)" <<'PY'
import json, os, sys
def events(name):
    return [json.loads(line) for line in open(os.path.join(sys.argv[1], name))]
user = sys.argv[2]
shader = events("shader.jsonl")
errors = [e for e in shader if e["event"] == "error"]
assert errors and all(e["kind"] == "shader" and e["line"] == 3 for e in errors), shader
assert all(os.path.realpath(e["file"]) == os.path.join(user, "broken/1.frag") for e in errors), shader
assert any("nosuch" in e["message"] for e in errors), shader
assert shader[-1] == {"event": "exit", "status": 2}, shader
config = events("config.jsonl")
assert config[0]["kind"] == "config" and config[0]["line"] == 2, config
assert os.path.realpath(config[0]["file"]) == os.path.join(user, "inc/bad.glsl"), config
assert config[0]["message"] == "unknown request type 'nosuchrequest'", config
assert config[-1] == {"event": "exit", "status": 2}, config
request = events("request.jsonl")
assert request[0]["kind"] == "config" and request[0]["message"].startswith("Invalid buffer size: 3"), request
assert request[-1] == {"event": "exit", "status": 2}, request
PY
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "--status-fd: a reader that goes away stops the events, not glava" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    mkfifo "$SANDBOX/status.pipe"
    cat > "$SANDBOX/epipe.sh" <<SH
head -n 1 < "$SANDBOX/status.pipe" > "$SANDBOX/first" &
GLAVA_WM_WAIT=0 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setprintframes true' \
    --status-fd=7 7> "$SANDBOX/status.pipe" 2> "$SANDBOX/glava.log" &
pid=\$!
for _ in \$(seq 100); do [ -s "$SANDBOX/first" ] && break; sleep 0.1; done
sleep 0.5; kill -USR1 \$pid  # its reload event goes to a pipe with no reader
sleep 3; kill -0 \$pid && echo alive > "$SANDBOX/alive"
kill -TERM \$pid; wait \$pid; echo \$? > "$SANDBOX/status.rc"
SH
    xvfb_run 320x240x24 bash "$SANDBOX/epipe.sh" > /dev/null 2>&1
    [ -s "$SANDBOX/first" ] && [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(cat "$SANDBOX/status.rc")" = 0 ] || { echo "exit $(cat "$SANDBOX/status.rc")"; cat "$SANDBOX/glava.log"; return 1; }
    grep -q "reloading" "$SANDBOX/glava.log" || { echo "no reload:"; cat "$SANDBOX/glava.log"; return 1; }
}

# command_run LINES...: glava on Xvfb with --pipe=fg, --status-fd=7 and -v, each LINE written to its stdin a second
# apart once the window is up (a LINE "USR1" sends a reload instead, "SH:command" runs the command), then SIGTERM.
# COMMAND_ENV, COMMAND_GEOMETRY and COMMAND_IDLE (default `-r 'setidle 0'`) change its environment and arguments
command_run() {
    mkfifo "$SANDBOX/stdin.fifo"
    local lines
    command -v xwininfo >/dev/null || skip "needs xwininfo"
    printf -v lines '%q ' "$@"
    cat > "$SANDBOX/commands.sh" <<SH
${COMMAND_ENV-} GLAVA_WM_WAIT=0 "$GLAVA" -v -a fifo -s "$SANDBOX/audio.fifo" ${COMMAND_GEOMETRY--r 'setgeometry 10 20 200 150'} ${COMMAND_IDLE--r 'setidle 0'} \
    --pipe=fg --status-fd=7 < "$SANDBOX/stdin.fifo" 7> "$SANDBOX/status.jsonl" > "$SANDBOX/glava.log" 2>&1 &
pid=\$!
exec 5> "$SANDBOX/stdin.fifo"
for _ in \$(seq 150); do grep -q '"event":"ready"' "$SANDBOX/status.jsonl" && break; sleep 0.1; done
for line in $lines; do
    case "\$line" in
        USR1) kill -USR1 \$pid ;;
        SH:*) eval "\${line#SH:}" ;;
        *)    printf '%s\n' "\$line" >&5 ;;
    esac
    sleep 1
done
xwininfo -id \$(sed -n 's/.*"window":"\([^"]*\)".*/\1/p' "$SANDBOX/status.jsonl" | tail -n 1) > "$SANDBOX/xwininfo" 2>&1
kill -0 \$pid && echo alive > "$SANDBOX/alive"
exec 5>&-
kill -TERM \$pid; wait \$pid
SH
    xvfb_run 640x480x24 bash "$SANDBOX/commands.sh" > /dev/null 2>&1
}

@test "--pipe: a name no stage reads warns, on stderr and as a status event; used names and background do not" {
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m circle --pipe=fg --pipe=fg2 --pipe=background \
        --pipe=c_radius:float --status-fd=1 < /dev/null
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ $output == *'Warning: --pipe=fg2: no shader stage reads @fg2; its values are ignored'* ]] || { echo "$output"; return 1; }
    [[ $output == *'{"event":"pipe","state":"unused","name":"fg2"}'* ]] || { echo "$output"; return 1; }
    run grep -c '"event":"pipe"' <<< "$output"
    [ "$output" = 1 ] || { echo "pipe events: $output"; return 1; }
    # a -D that replaces the setting holding the binding: the binding is gone, and that is the warning's case
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m bars -D 'PALETTE=#aa0000' --pipe=fg < /dev/null
    [[ $output == *'Warning: --pipe=fg: no shader stage reads @fg'* ]] || { echo "$output"; return 1; }
}

@test "setversion the driver lacks: a config error naming the version, not an X protocol error" {
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -r 'setversion 9 9' --status-fd=1 < /dev/null
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *'Failed to create an OpenGL 9.9 core context'* ]] || { echo "$output"; return 1; }
    [[ $output == *'{"event":"error","kind":"config"'*'OpenGL 9.9'* ]] || { echo "$output"; return 1; }
    [[ $output != *'X Error of failed request'* ]] || { echo "$output"; return 1; }
}

@test "--pipe: the default binding, alone or beside named ones, compiles where '__' names are refused (NVIDIA)" {
    # the default binding's uniforms were _IN__ and _SET__ in every stage: Mesa accepts them, NVIDIA refuses them
    # (run with GLAVA_TEST_RENDER=1 on an NVIDIA display to cover that); backdrop runs graph like this
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m graph --pipe=vscale:float --pipe=gradient:float --pipe \
        < /dev/null
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m bars --pipe < /dev/null
    [ "$status" -eq 0 ] || { echo "bare --pipe: $output"; return 1; }
    # no module reads it: a bare --pipe opens the pipe for commands, which is no reason to warn
    [[ $output != *"no shader stage reads"* ]] || { echo "bare --pipe: $output"; return 1; }
}

@test "setxwintype desktop under KWin: a desktop shell's window mapped after GLava's does not hide it" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    command -v kwin_x11 >/dev/null && command -v dbus-run-session >/dev/null && command -v "${CC:-cc}" >/dev/null \
        || skip "needs kwin_x11, dbus-run-session and a C compiler (optional)"
    # plasmashell's stand-in: a full-screen desktop-type window on every desktop, mapped after GLava's
    cat > "$SANDBOX/fakedesk.c" <<'C'
#include <X11/Xlib.h>
#include <X11/Xatom.h>
#include <unistd.h>
int main(void) {
    Display* d = XOpenDisplay(NULL);
    int s = DefaultScreen(d);
    Window w = XCreateSimpleWindow(d, RootWindow(d, s), 0, 0, DisplayWidth(d, s), DisplayHeight(d, s), 0, 0, 0xff0000);
    Atom desk = XInternAtom(d, "_NET_WM_WINDOW_TYPE_DESKTOP", False);
    unsigned long all = 0xFFFFFFFF;
    XChangeProperty(d, w, XInternAtom(d, "_NET_WM_WINDOW_TYPE", False), XA_ATOM, 32, PropModeReplace,
                    (unsigned char*) &desk, 1);
    XChangeProperty(d, w, XInternAtom(d, "_NET_WM_DESKTOP", False), XA_CARDINAL, 32, PropModeReplace,
                    (unsigned char*) &all, 1);
    XMapWindow(d, w);
    XFlush(d);
    for (;;) pause();
}
C
    "${CC:-cc}" -o "$SANDBOX/fakedesk" "$SANDBOX/fakedesk.c" -lX11
    cat > "$SANDBOX/kwin.sh" <<SH
export HOME="$SANDBOX/kwinhome" XDG_CONFIG_HOME="$SANDBOX/kwinhome/.config" XDG_CACHE_HOME="$SANDBOX/kwinhome/.cache" \\
    XDG_DATA_HOME="$SANDBOX/kwinhome/.local/share" XDG_RUNTIME_DIR="$SANDBOX/kwinrun" QT_QPA_PLATFORM=xcb
mkdir -p "\$XDG_CONFIG_HOME" "\$XDG_RUNTIME_DIR"; chmod 700 "\$XDG_RUNTIME_DIR"
kwin_x11 > "$SANDBOX/kwin.log" 2>&1 &
for _ in \$(seq 100); do xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | grep -q window && break; sleep 0.1; done
GLAVA_WM_WAIT=0 "$GLAVA" -v -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 20 20 200 150' -r 'setxwintype "desktop"' \\
    --print-window > "$SANDBOX/glava.log" 2>&1 &
for _ in \$(seq 150); do grep -q '^0x' "$SANDBOX/glava.log" && break; sleep 0.1; done
sleep 1
"$SANDBOX/fakedesk" &
sleep 4
xprop -root _NET_CLIENT_LIST_STACKING > "$SANDBOX/stacking"
kill \$(jobs -p); wait
SH
    xvfb_run 320x240x24 dbus-run-session -- bash "$SANDBOX/kwin.sh" > /dev/null 2>&1
    local win
    win=$(grep -m1 '^0x' "$SANDBOX/glava.log") || { cat "$SANDBOX/glava.log" "$SANDBOX/kwin.log"; return 1; }
    # GLava's window is the topmost again: last in the stacking list (the stand-in's is before it)
    local top
    top=$(grep -o '0x[0-9a-f]*' "$SANDBOX/stacking" | tail -n 1)
    [ "$(grep -o '0x[0-9a-f]*' "$SANDBOX/stacking" | wc -l)" -ge 2 ] && [ $((top)) -eq $((win)) ] \
        && grep -q "Another desktop window covers GLava: raising it" "$SANDBOX/glava.log" \
        || { echo "window $win"; cat "$SANDBOX/stacking" "$SANDBOX/glava.log"; return 1; }
}

# monitor_shim: an LD_PRELOAD shim whose XRRGetMonitors lists the monitors in $GLAVA_TEST_MONITORS ("NAME X Y W H
# [primary]" a line), read on each call: Xvfb has one monitor and ignores xrandr --setmonitor
monitor_shim() {
    command -v "${CC:-cc}" >/dev/null || skip "needs a C compiler for the XRandR shim"
    cat > "$SANDBOX/monitors.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <X11/Xlib.h>
#include <X11/extensions/Xrandr.h>
XRRMonitorInfo* XRRGetMonitors(Display* d, Window w, Bool active, int* n) {
    (void) w; (void) active;
    XRRMonitorInfo* m = calloc(16, sizeof(*m));
    FILE* f = fopen(getenv("GLAVA_TEST_MONITORS"), "r");
    char name[64], extra[16];
    char line[256];
    *n = 0;
    while (f && *n < 16 && fgets(line, sizeof(line), f)) {
        XRRMonitorInfo* i = &m[*n];
        extra[0] = '\0';
        if (sscanf(line, "%63s %d %d %d %d %15s", name, &i->x, &i->y, &i->width, &i->height, extra) < 5)
            continue;
        i->name    = XInternAtom(d, name, False);
        i->primary = !strcmp(extra, "primary");
        ++*n;
    }
    if (f) fclose(f);
    return m;
}
void XRRFreeMonitors(XRRMonitorInfo* m) { free(m); }
C
    "${CC:-cc}" -shared -fPIC -o "$SANDBOX/monitors.so" "$SANDBOX/monitors.c" -lX11 \
        || skip "the XRandR shim does not build (no Xrandr headers)"
}

@test "setmonitor: an idle glava (silent input) still follows a monitor change" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    monitor_shim
    printf 'L 0 0 160 240\nR 160 0 160 240 primary\n' > "$SANDBOX/monitors"
    local mon="$SANDBOX/monitors"
    # the FIFO stays silent: idle after half a second, then R grows to the whole screen
    COMMAND_ENV="ASAN_OPTIONS=${ASAN_OPTIONS:+$ASAN_OPTIONS:}verify_asan_link_order=0 LD_PRELOAD=$SANDBOX/monitors.so GLAVA_TEST_MONITORS=$mon" \
        COMMAND_GEOMETRY="--monitor R -r 'setgeometry 10 10 50% 50%'" COMMAND_IDLE="-r 'setidle 0.5'" \
        command_run "SH:sleep 1" "SH:printf 'R 0 0 320 240\n' > $mon" "SH:sleep 1"
    grep -q "rendering paused" "$SANDBOX/glava.log" || { echo "never idle:"; cat "$SANDBOX/glava.log"; return 1; }
    grep -q '"event":"placed","monitor":"R","x":10,"y":10,"width":160,"height":120' "$SANDBOX/status.jsonl" \
        || { cat "$SANDBOX/status.jsonl" "$SANDBOX/glava.log"; return 1; }
    ! grep -q "rendering$" "$SANDBOX/glava.log" || { echo "sound came back:"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "setmonitor: setgeometry counts from the monitor, in pixels or percent, and follows monitor changes" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    monitor_shim
    printf 'L 0 0 160 240\nR 160 0 160 240 primary\n' > "$SANDBOX/monitors"
    local mon="$SANDBOX/monitors"
    # an ASan build checks that its runtime is the first library loaded: the shim is preloaded before it
    COMMAND_ENV="ASAN_OPTIONS=${ASAN_OPTIONS:+$ASAN_OPTIONS:}verify_asan_link_order=0 LD_PRELOAD=$SANDBOX/monitors.so GLAVA_TEST_MONITORS=$mon" \
        COMMAND_GEOMETRY="--monitor R -r 'setgeometry 10 10 50% 50%'" \
        command_run "SH:printf 'R 0 0 320 240\n' > $mon" "SH:sleep 1" \
            "SH:: > $mon" "SH:sleep 1" '#request setmonitor primary' \
            "SH:printf 'L 0 0 160 240\nR 160 0 160 240 primary\n' > $mon" "SH:sleep 1" \
            '#request setmonitor 0' '#request setgeometry 25% 0 100% 50%' '#request setmonitor nosuch'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    run python3 -I - "$SANDBOX/status.jsonl" <<'PY'
import json, sys
events = [json.loads(line) for line in open(sys.argv[1])]
geo = lambda e: (e["x"], e["y"], e["width"], e["height"])
ready = [e for e in events if e["event"] == "ready"]
assert geo(ready[0]) == (170, 10, 80, 120), ready[0]          # 10 10 50% 50% of R (160 0 160 240)
placed = [(e["monitor"], geo(e)) for e in events if e["event"] == "placed"]
assert placed == [("R", (10, 10, 160, 120)),                    # R grew to the whole screen
                  ("R", (170, 10, 80, 120)),                    # R is back where it was
                  ("0", (10, 10, 80, 120)),                     # the leftmost monitor, L
                  ("0", (40, 0, 160, 120))], placed             # 25% 0 100% 50% of L
# R goes; a live setmonitor primary is refused (no monitors), so R stays followed and is what comes back
monitor = [(e["state"], e["name"]) for e in events if e["event"] == "monitor"]
assert monitor == [("missing", "R"), ("missing", "primary"), ("present", "R"), ("missing", "nosuch")], monitor
PY
    [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/status.jsonl" "$SANDBOX/glava.log"; return 1; }
    grep -qF 'Warning: setmonitor: no monitor "R" (no RandR 1.5 monitors)' "$SANDBOX/glava.log" \
        && grep -qF 'Warning: setmonitor: no monitor "nosuch" (monitors: L, R)' "$SANDBOX/glava.log" \
        || { cat "$SANDBOX/glava.log"; return 1; }
    # the window is where the last placed event says: setmonitor nosuch left it there
    grep -q "Absolute upper-left X: *40$" "$SANDBOX/xwininfo" && grep -q "Width: 160$" "$SANDBOX/xwininfo" \
        || { cat "$SANDBOX/xwininfo"; return 1; }
}

@test "setmonitor: a reload while the monitor is away leaves the window where it is, and says nothing twice" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    monitor_shim
    printf 'L 0 0 160 240\nR 160 0 160 240 primary\n' > "$SANDBOX/monitors"
    local mon="$SANDBOX/monitors"
    COMMAND_ENV="ASAN_OPTIONS=${ASAN_OPTIONS:+$ASAN_OPTIONS:}verify_asan_link_order=0 LD_PRELOAD=$SANDBOX/monitors.so GLAVA_TEST_MONITORS=$mon" \
        COMMAND_GEOMETRY="--monitor R -r 'setgeometry 10 10 50% 50%'" \
        command_run "SH:printf 'L 0 0 160 240\n' > $mon" "SH:sleep 1" '#reload' \
            "SH:xwininfo -id \$(sed -n 's/.*\"window\":\"\([^\"]*\)\".*/\1/p' $SANDBOX/status.jsonl | tail -n 1) > $SANDBOX/away" \
            "SH:printf 'R 100 0 160 240\n' > $mon" "SH:sleep 1"
    grep -q "Absolute upper-left X: *170$" "$SANDBOX/away" && grep -q "Width: 80$" "$SANDBOX/away" && grep -q "Height: 120$" "$SANDBOX/away" \
        || { cat "$SANDBOX/away" "$SANDBOX/glava.log"; return 1; }
    grep -q '"event":"reload"' "$SANDBOX/status.jsonl" || { cat "$SANDBOX/status.jsonl"; return 1; }
    [ "$(grep -c '"state":"missing"' "$SANDBOX/status.jsonl")" = 1 ] || { cat "$SANDBOX/status.jsonl"; return 1; }
    # and it follows the monitor once it is back
    grep -q '"state":"present"' "$SANDBOX/status.jsonl" && grep -q "Absolute upper-left X: *110$" "$SANDBOX/xwininfo" \
        || { cat "$SANDBOX/status.jsonl" "$SANDBOX/xwininfo"; return 1; }
}
@test "setgeometry in percent of the screen; --list=monitors and --monitor with Xvfb's own monitor" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    cat > "$SANDBOX/mon.sh" <<SH
"$GLAVA" --list=monitors > "$SANDBOX/list"
GLAVA_WM_WAIT=0 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" "\$@" --status-fd=7 7> "$SANDBOX/status.jsonl" \
    > "$SANDBOX/glava.log" 2>&1 &
pid=\$!
for _ in \$(seq 150); do grep -q '"event":"ready"' "$SANDBOX/status.jsonl" && break; sleep 0.1; done
kill -TERM \$pid; wait \$pid
SH
    local args want
    for args in "-r|setgeometry 25% 50% 50% 25%" "--monitor|0|-r|setgeometry 25% 50% 50% 25%" \
                "--monitor|nosuch|-r|setgeometry 30 40 100 50"; do
        IFS='|' read -r -a a <<< "$args"
        xvfb_run 320x240x24 bash "$SANDBOX/mon.sh" "${a[@]}" > /dev/null 2>&1
        case $args in
            *nosuch*) want='"x":30,"y":40,"width":100,"height":50' ;;
            *)        want='"x":80,"y":120,"width":160,"height":60' ;;
        esac
        grep -qF "$want" "$SANDBOX/status.jsonl" || { echo "$args"; cat "$SANDBOX/status.jsonl" "$SANDBOX/glava.log"; return 1; }
    done
    grep -qF 'no monitor "nosuch" (monitors: screen)' "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(cat "$SANDBOX/list")" = "$(printf 'screen\t320x240+0+0\t')" ] || { cat -A "$SANDBOX/list"; return 1; }
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -r 'setgeometry 0 0 50%x 10'
    [ "$status" -eq 2 ] && [[ $output == *"setgeometry: WIDTH is not a percentage: '50%x'"* ]] \
        || { echo "$status: $output"; return 1; }
}

@test "--pipe: a #define that does not compile leaves the running shaders, and is dropped; live requests stay" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command_run '#request setgeometry 40 50 300 220' '#define BAR_WIDTH abc' '#reload' USR1
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    # one failure: the SIGUSR1 reload after it no longer has the bad define
    [ "$(grep -c 'Reload failed: ' "$SANDBOX/glava.log")" = 1 ] || { cat "$SANDBOX/glava.log"; return 1; }
    run python3 -I - "$SANDBOX/status.jsonl" <<'PY'
import json, sys
events = list(map(json.loads, open(sys.argv[1])))
names = [e["event"] for e in events]
assert names.count("reload_failed") == 1, names
assert any(e["event"] == "error" and e["kind"] == "shader" for e in events), names
# no ready for the failed reload; the SIGUSR1 one keeps the live setgeometry
ready = [(e["x"], e["y"], e["width"], e["height"]) for e in events if e["event"] == "ready"]
assert ready == [(10, 20, 200, 150), (40, 50, 300, 220)], ready
PY
    [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
    grep -q "Width: 300" "$SANDBOX/xwininfo" || { cat "$SANDBOX/xwininfo"; return 1; }
}

@test "SIGTERM during a --pipe #reload ends glava (the signal waits for the new renderer, not the old one)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    # a window setting changes, so the reload makes a new window (the slow path). TERM lands before the main loop has
    # read the #reload (0), while the reload runs, or after it; each time glava must end
    local delay
    for delay in 0 0.1 0.4; do
        rm -f "$SANDBOX/in" "$SANDBOX/result"
        cat > "$SANDBOX/term.sh" <<SH
mkfifo "$SANDBOX/in"
GLAVA_WM_WAIT=0 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' --pipe=x:float \
    --status-fd=3 3> "$SANDBOX/status.jsonl" < "$SANDBOX/in" > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
exec 5> "$SANDBOX/in"
for _ in \$(seq 150); do grep -q '"event":"ready"' "$SANDBOX/status.jsonl" && break; sleep 0.1; done
printf '#request setopacity "none"\n#reload\n' >&5
sleep $delay
kill -TERM \$glava
for _ in \$(seq 100); do kill -0 \$glava 2>/dev/null || break; sleep 0.1; done
if kill -0 \$glava 2>/dev/null; then echo running > "$SANDBOX/result"; kill -KILL \$glava; fi
wait \$glava; echo "rc \$?" >> "$SANDBOX/result"
exec 5>&-
SH
        xvfb_run 320x240x24 bash "$SANDBOX/term.sh" > /dev/null 2>&1
        run cat "$SANDBOX/result"
        [ "$output" = "rc 0" ] || { echo "TERM $delay s after: $output"; cat "$SANDBOX/glava.log" "$SANDBOX/status.jsonl"; return 1; }
    done
}

@test "--pipe: a #define the preprocessor refuses fails the reload, and glava keeps running" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    # COLOR #zz is a bad color; @nosuch_ without a default; then a good reload goes through
    command_run '#define COLOR #zz' '#reload' '#define BAR_WIDTH @nosuch_' '#reload' '#define BAR_WIDTH 4' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    run grep -c 'Reload failed: the configuration has an error; the running shaders stay' "$SANDBOX/glava.log"
    [ "$output" = 2 ] || { echo "failed reloads: $output"; cat "$SANDBOX/glava.log"; return 1; }
    run grep -c '"event":"reload_failed"' "$SANDBOX/status.jsonl"
    [ "$output" = 2 ] || { cat "$SANDBOX/status.jsonl"; return 1; }
    grep -q '"event":"error","kind":"config"' "$SANDBOX/status.jsonl" || { cat "$SANDBOX/status.jsonl"; return 1; }
    # the last reload: the bad defines were dropped, BAR_WIDTH 4 kept, the renderer replaced
    [ "$(grep -c '"event":"reload"' "$SANDBOX/status.jsonl")" -ge 1 ] || { cat "$SANDBOX/status.jsonl"; return 1; }
    [ "$(grep -c '"event":"ready"' "$SANDBOX/status.jsonl")" -ge 2 ] || { cat "$SANDBOX/status.jsonl"; return 1; }
}

@test "--status-fd: a reload that fails before the window is up does not lose the ready event" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    # a window manager's stand-in that maps the window 3 s after it asks; the bad reload is in the pipe from the start
    cat > "$SANDBOX/slow_wm.py" <<'PY'
import ctypes, time
x = ctypes.CDLL("libX11.so.6")
x.XOpenDisplay.restype = ctypes.c_void_p
x.XDefaultRootWindow.restype = ctypes.c_ulong
x.XDefaultRootWindow.argtypes = [ctypes.c_void_p]
x.XSelectInput.argtypes = [ctypes.c_void_p, ctypes.c_ulong, ctypes.c_long]
x.XSync.argtypes = [ctypes.c_void_p, ctypes.c_int]
x.XNextEvent.argtypes = [ctypes.c_void_p, ctypes.c_void_p]
x.XMapWindow.argtypes = [ctypes.c_void_p, ctypes.c_ulong]
d = x.XOpenDisplay(None)
x.XSelectInput(d, x.XDefaultRootWindow(d), 1 << 20)  # SubstructureRedirectMask
x.XSync(d, 0)
print("ready", flush=True)
event = (ctypes.c_ulong * 24)()
while True:
    x.XNextEvent(d, event)
    if event[0] & 0xffffffff == 20:  # MapRequest: type, serial, send_event, display, parent, window
        time.sleep(3)
        x.XMapWindow(d, event[5])
        x.XSync(d, 0)
PY
    cat > "$SANDBOX/early.sh" <<SH
python3 -I "$SANDBOX/slow_wm.py" > "$SANDBOX/wm" 2>&1 &
wm=\$!
for _ in \$(seq 100); do grep -q ready "$SANDBOX/wm" && break; sleep 0.1; done
mkfifo "$SANDBOX/in"
GLAVA_WM_WAIT=0 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 10 20 200 150' --pipe=fg --status-fd=7 \\
    < "$SANDBOX/in" 7> "$SANDBOX/status.jsonl" 2> "$SANDBOX/glava.log" &
pid=\$!
printf '#define COLOR #zz\n#reload\n' > "$SANDBOX/in"
for _ in \$(seq 150); do grep -q '"event":"ready"' "$SANDBOX/status.jsonl" && break; sleep 0.1; done
kill \$pid; wait \$pid
kill \$wm; wait
SH
    xvfb_run 320x240x24 bash "$SANDBOX/early.sh" > /dev/null 2>&1 || true
    run grep -o '"event":"[a-z_]*"' "$SANDBOX/status.jsonl"
    [[ $output == *reload_failed*ready*exit* ]] || { echo "$output"; cat "$SANDBOX/glava.log" "$SANDBOX/wm"; return 1; }
    [ "$(grep -c '"event":"ready"' "$SANDBOX/status.jsonl")" -eq 1 ]
}

@test "--pipe: a failed reload puts back the window it moved" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    "$GLAVA" --copy-config >/dev/null
    sed -i 's/^#request setgeometry .*/#request setgeometry 10 20 200 150/' "$USERDIR/rc.glsl"
    # the new geometry comes from rc.glsl, so the failed reload's rd_new moves the window before compiling
    COMMAND_GEOMETRY= command_run \
        "SH:sed -i 's/^#request setgeometry .*/#request setgeometry 40 50 300 220/' '$USERDIR/rc.glsl'" \
        '#define BAR_WIDTH abc' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    grep -q 'Reload failed: ' "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    grep -q "Width: 200" "$SANDBOX/xwininfo" && grep -q "Height: 150" "$SANDBOX/xwininfo" \
        || { cat "$SANDBOX/xwininfo"; return 1; }
}

# opacity_shot WALLPAPER: glava (native opacity, rc.glsl's default) on an Xvfb display with no compositor, after feh
# sets a wallpaper of color WALLPAPER (none: no wallpaper); prints the share of the screen in that color, 0-100
opacity_shot() {
    need_shots feh
    # quiet: ImageMagick 7 warns that convert is deprecated, and callers read this function's output
    convert -size 320x240 "xc:${1/none/#000000}" "$SANDBOX/wall.png" 2>/dev/null
    cat > "$SANDBOX/opacity.sh" <<SH
# a client that stays: Xvfb resets (dropping the wallpaper) when its last client leaves
xprop -root -spy > /dev/null 2>&1 &
holder=\$!
sleep 0.5
[ "$1" = none ] || feh --bg-fill "$SANDBOX/wall.png"
GLAVA_WM_WAIT=0 timeout 30 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 320 240' -r 'setidle 0' \
    -r 'setprintframes true' > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
wait_frames "$SANDBOX/glava.log" 2 \$glava && shoot "$SANDBOX/shot.png"
kill \$glava \$holder 2>/dev/null
wait
SH
    xvfb_run 320x240x24 bash "$SANDBOX/opacity.sh" > /dev/null 2>&1
    [ -f "$SANDBOX/shot.png" ] || { cat "$SANDBOX/glava.log"; return 1; }
    python3 -I - "$SANDBOX/shot.png" "${1/none/#000000}" <<'PY'
import sys
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
want = tuple(int(sys.argv[2][i:i + 2], 16) for i in (1, 3, 5))
px = im.tobytes()
n = sum(1 for i in range(0, len(px), 3) if tuple(px[i:i + 3]) == want)
print(100 * n // (im.width * im.height))
PY
}

@test "started before the compositor: glava copies the wallpaper, then reloads for native opacity once one runs" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a compositor"
    need_shots feh
    convert -size 320x240 "xc:#204060" "$SANDBOX/wall.png" 2>/dev/null
    # owns the selection a compositor does
    cat > "$SANDBOX/compositor.py" <<'PY'
import ctypes, time
x = ctypes.CDLL("libX11.so.6")
x.XOpenDisplay.restype = x.XDefaultRootWindow.restype = x.XCreateSimpleWindow.restype = x.XInternAtom.restype = ctypes.c_void_p
V, U = ctypes.c_void_p, ctypes.c_ulong
x.XDefaultRootWindow.argtypes = [V]
x.XCreateSimpleWindow.argtypes = [V, V] + [ctypes.c_int] * 5 + [U, U]
x.XInternAtom.argtypes = [V, ctypes.c_char_p, ctypes.c_int]
x.XSetSelectionOwner.argtypes = [V, V, V, U]
x.XSync.argtypes = [V, ctypes.c_int]
d = x.XOpenDisplay(None)
w = x.XCreateSimpleWindow(d, x.XDefaultRootWindow(d), 0, 0, 1, 1, 0, 0, 0)
x.XSetSelectionOwner(d, x.XInternAtom(d, b"_NET_WM_CM_S0", 0), w, 0)
x.XSync(d, 0)
time.sleep(60)
PY
    cat > "$SANDBOX/late.sh" <<SH
xprop -root -spy > /dev/null 2>&1 & holder=\$!
sleep 0.5
feh --bg-fill "$SANDBOX/wall.png"
GLAVA_WM_WAIT=0 timeout 40 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 320 240' --print-window \
    -r 'setidle 1' > "$SANDBOX/glava.log" 2>&1 & glava=\$!
ids() { grep -cE '^0x[0-9a-f]+\$' "$SANDBOX/glava.log"; }
wait_ids() { for _ in \$(seq 150); do (( \$(ids) >= \$1 )) && return; sleep 0.1; done; return 1; }
wait_ids 1 || echo "no window"
sleep 1.5
echo "windows before: \$(ids)"
python3 -I "$SANDBOX/compositor.py" & cm=\$!
wait_ids 2 || echo "no new window"
xwininfo -id "\$(grep -E '^0x[0-9a-f]+\$' "$SANDBOX/glava.log" | tail -n 1)" | grep Depth
sleep 2.5
echo "windows after: \$(ids)"
kill \$glava \$holder \$cm
wait
SH
    run xvfb_run 320x240x24 bash "$SANDBOX/late.sh"
    [[ $output == *"windows before: 1"*"Depth: 32"*"windows after: 2"* ]] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
    grep -q 'A compositor started' "$SANDBOX/glava.log"
}

@test "with no compositor, native opacity copies the wallpaper instead of drawing black, and says so" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a compositor"
    need_shots feh
    run opacity_shot '#204060'
    # the bars cover part of the window; the wallpaper shows around them
    (( output > 30 )) || { echo "wallpaper $output%"; cat "$SANDBOX/glava.log"; return 1; }
    grep -qF 'no compositor is running, so setopacity "native" would draw a black window: using "xroot"' \
        "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    run opacity_shot none
    grep -qF 'has no wallpaper pixmap (_XROOTPMAP_ID) for "xroot" to copy' "$SANDBOX/glava.log" \
        || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe #request setgeometry moves and resizes the window live, and a reload keeps it" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command_run '#request setgeometry 40 50 300 220' USR1
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    run python3 -I - "$SANDBOX/status.jsonl" <<'PY'
import json, sys
ready = [e for e in map(json.loads, open(sys.argv[1])) if e["event"] == "ready"]
assert [(r["x"], r["y"], r["width"], r["height"]) for r in ready] == [(10, 20, 200, 150), (40, 50, 300, 220)], ready
PY
    [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
    grep -q "Width: 300" "$SANDBOX/xwininfo" && grep -q "Height: 220" "$SANDBOX/xwininfo" \
        || { cat "$SANDBOX/xwininfo"; return 1; }
}

@test "--pipe #request: setidle and setprintframes apply live, beside value lines" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command_run '#request setprintframes true' 'fg = #ff0000' '#request setidle 0.5' '  #request  setidle  0 '
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    grep -q "FPS: " "$SANDBOX/glava.log" || { echo "no frames printed:"; cat "$SANDBOX/glava.log"; return 1; }
    grep -q "Idle: input silent for 0.5s" "$SANDBOX/glava.log" || { echo "not idle:"; cat "$SANDBOX/glava.log"; return 1; }
    grep -q "Idle: off, rendering" "$SANDBOX/glava.log" || { echo "setidle 0 did not wake it:"; cat "$SANDBOX/glava.log"; return 1; }
    ! grep -q "Bad\|not bound" "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    # the same as status events, in order
    run grep -o '"event":"idle","state":"[a-z]*"' "$SANDBOX/status.jsonl"
    [ "$output" = $'"event":"idle","state":"on"\n"event":"idle","state":"off"' ] || { cat "$SANDBOX/status.jsonl"; return 1; }
}

@test "a soft reload while idle stays idle: sound after it sends the idle event off, silence no second on" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    # silent from the start: idle after 2 s; a reload, well over setidle of silence, another reload (one that fails
    # too), then sound within setidle of the last reload
    COMMAND_IDLE="-r 'setidle 2'" command_run 'SH:sleep 3' '#reload' 'SH:sleep 3' '#define BAR_WIDTH abc' '#reload' \
        '#reload' "SH:timeout 5 python3 -I -c 'import os
for _ in range(20): os.write(1, os.urandom(4096))' > '$SANDBOX/audio.fifo'"
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    run python3 -I - "$SANDBOX/status.jsonl" <<'PY'
import json, sys
seq = [e["event"] + e.get("state", "") for e in map(json.loads, open(sys.argv[1]))
       if e["event"] in ("idle", "reload", "reload_failed")]
assert seq[:5] == ["idleon", "reload", "reload_failed", "reload", "idleoff"], seq
PY
    [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe #request setframerate applies live: the frame limiter follows it" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command_run '#request setframerate 0' '#request setprintframes true' 'SH:sleep 2' '#request setframerate 5' \
        'SH:sleep 3'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    # one FPS line a second: unlimited (llvmpipe draws hundreds), then 5
    run python3 -I - "$SANDBOX/glava.log" <<'PY'
import re, sys
fps = [float(m.group(1)) for m in re.finditer(r"^FPS: ([0-9.]+)", open(sys.argv[1]).read(), re.M)]
assert len(fps) >= 4 and max(fps[:2]) > 30 and 3 <= fps[-1] <= 7, fps
PY
    [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe #request: an unknown request, or bad arguments, only warn" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command_run '#request setopacity bogus' '#request nosuchrequest 1' '#request setgeometry 1 2 3' '#request setgeometry a 0 10 10' \
        '#request setgeometry 0 0 0 10' '#request setchannel sideways' '#request setbg "ff0000' '#request' \
        '#request setidle 0 extra' '#requestsetidle 1' '#request setgeometry 5 6 120 90'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    local want
    for want in "#request setopacity: \"bogus\" is not one of: native xroot none" \
                "#request nosuchrequest: no such request (glava --list=requests lists them)" \
                "#request setgeometry takes 4 arguments, got 3" \
                "#request setgeometry: X is not a number of pixels or a percentage: 'a'" \
                "#request setgeometry: WIDTH must be above 0, got '0'" \
                "#request setchannel: \"sideways\" is not left, right, mono or both" \
                "#request setbg: unterminated quote" \
                "#request needs a request name" \
                "#request setidle takes 1 argument, got 2"; do
        grep -qF -- "--pipe: $want" "$SANDBOX/glava.log" || { echo "missing: $want"; cat "$SANDBOX/glava.log"; return 1; }
    done
    # `#requestsetidle 1` is no command: a line without `=` is a value for the default binding, unbound here
    grep -q 'Variable name not bound: "_"' "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    grep -q "Width: 120" "$SANDBOX/xwininfo" || { cat "$SANDBOX/xwininfo"; return 1; }
}

@test "--pipe: TRUE and False, which the pipe takes, do not break the reload that meets them again" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    # a quoted number with a space, which only the pipe took, is refused
    command_run '#request setfullscreencheck TRUE' '#request setprintframes False' '#request setmirror True' \
        '#request setidle "5 "' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c '"event":"reload"' "$SANDBOX/status.jsonl")" = 1 ] || { cat "$SANDBOX/glava.log"; return 1; }
    ! grep -q '"event":"reload_failed"' "$SANDBOX/status.jsonl" || { cat "$SANDBOX/glava.log"; return 1; }
    grep -qF -- '--pipe: #request setidle: argument 1 is not float: "5 "' "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    local v
    for v in TRUE False t 0; do
        run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -r "setprintframes $v"
        [ "$status" -eq 0 ] || { echo "-r setprintframes $v: $output"; return 1; }
    done
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -r "setprintframes maybe"
    [ "$status" -eq 2 ] || { echo "maybe: $status $output"; return 1; }
}

@test "--pipe refuses nan and inf, in values and in requests" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command_run 'fg = nan,0,0,1' 'fg = 0,0,-inf,1' '#request setgravitystep nan' '#request timecycle inf' \
        '#request setsmoothratio infinity' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    local want
    for want in 'Bad vec4 value for "fg", ignored: "nan,0,0,1"' 'Bad vec4 value for "fg", ignored: "0,0,-inf,1"' \
                '--pipe: #request setgravitystep: argument 1 is not float: "nan"' \
                '--pipe: #request timecycle: argument 1 is not float: "inf"' \
                '--pipe: #request setsmoothratio: argument 1 is not float: "infinity"'; do
        grep -qF -- "$want" "$SANDBOX/glava.log" || { echo "missing: $want"; cat "$SANDBOX/glava.log"; return 1; }
    done
}

@test "--pipe=background keeps its color over a #reload" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    pipe_module
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(0.0); }\n' > "$USERDIR/pipe2/2.frag"
    PIPE_ARGS="--pipe=background --pipe=fg -v" run pipe_brightness $'background = #ffffff\n#reload\n'
    (( output > 200 )) || { echo "brightness $output; glava: $(cat "$SANDBOX/glava.log")"; return 1; }
    grep -q "Keeping the window" "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe #request: a kept request its handler would refuse only warns, and the reload goes on" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command_run '#request setbg #ff0000' '#request uniform bass x' '#request transform a b' '#request settitle ""' \
        '#request setbufsize 5' '#request setsamplerate 0' '#request setsmoothratio 0.5' '#request timecycle -1' \
        '#request setreference -1' '#request setavgframes 17' '#request setsamplesize 6' '#request setlatency 9999' \
        '#request setautogain 2' '#request setautogainrelease -1' '#request setbg nothex' '#request mod nosuch' \
        '#request setframerate -1' '#request setidle -1' \
        '#request setversion 2 1' '#request setversion 4 7' '#request setshaderversion 120' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    local want
    for want in "#request uniform only works inside a module's shaders" \
                "#request transform only works inside a module's shaders" \
                "#request settitle: argument 1 is empty" \
                "#request setbufsize: 5 is out of range" "#request setsamplerate: 0 is out of range" \
                "#request setsmoothratio: 0.5 is out of range" "#request timecycle: -1 is below 0" \
                "#request setreference: -1 is out of range" "#request setavgframes: 17 is out of range" \
                "#request setsamplesize: 6 is out of range" "#request setlatency: 9999 is out of range" \
                "#request setautogain: 2 is out of range" "#request setautogainrelease: -1 is out of range" \
                "#request setframerate: -1 is out of range" "#request setidle: -1 is out of range" \
                "#request setbg: not a color: \"nothex\"" "#request mod: no module 'nosuch'" \
                "#request setversion 2 1: not an OpenGL version GLava runs on (3.3, 4.0-4.6)" \
                "#request setversion 4 7: not an OpenGL version" \
                "#request setshaderversion 120: not a GLSL version GLava's shaders use (330, 400-460)"; do
        grep -qF -- "--pipe: $want" "$SANDBOX/glava.log" || { echo "missing: $want"; cat "$SANDBOX/glava.log"; return 1; }
    done
    # setbg #ff0000 (live, then kept with its #) and the reload both went through
    [ "$(grep -c '"event":"ready"' "$SANDBOX/status.jsonl")" -ge 2 ] || { cat "$SANDBOX/status.jsonl"; return 1; }
}

@test "the request limits a kept pipe request is checked against are the handlers' own" {
    # each value the pipe refuses is refused by -r too, and the limits themselves pass both
    local req
    for req in 'setbufsize 5' 'setsamplerate 0' 'setsmoothratio 0.5' 'timecycle -1' 'setreference -1' \
               'setavgframes 17' 'setsamplesize 6' 'setlatency 9999' 'setbg nothex' 'setautogain 2' \
               'setautogainattack 61' 'setautogainrelease -1' 'setframerate -1' 'setidle -1' 'setidle inf'; do
        run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -r "$req"
        [ "$status" -eq 2 ] || { echo "-r $req: $status $output"; return 1; }
    done
    for req in 'setsamplerate 1000' 'setsmoothratio 1' 'timecycle 0' 'setreference 0' 'setavgframes 16' \
               'setsamplesize 4' 'setlatency 2000' 'setbg #ff0000' 'setautogain 1' 'setautogainattack 60' \
               'setautogainrelease 0' 'setframerate 0' 'setidle 0'; do
        run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -r "$req"
        [ "$status" -eq 0 ] || { echo "-r $req: $status $output"; return 1; }
    done
    # the buffer settings depend on each other: one read (setsamplesize / 4 frames) must fit in setbufsize
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -r 'setbufsize 64' -r 'setsamplesize 256'
    [ "$status" -eq 0 ] || { echo "$status $output"; return 1; }
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -r 'setbufsize 64'
    [ "$status" -eq 2 ] || { echo "$status $output"; return 1; }
}

@test "setbufsize / setbufscale wider than GL_MAX_TEXTURE_SIZE is a config error naming the limit" {
    run on_display timeout 60 "$GLAVA" "${AUDIO[@]}" --check -r 'setbufsize 1048576' -r 'setbufscale 2' < /dev/null
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *'is 524288 samples a texture, more than this driver'"'"'s GL_MAX_TEXTURE_SIZE'* ]] \
        || { echo "$output"; return 1; }
    [[ $output != *'frambuffer'* ]] || { echo "$output"; return 1; }
}

@test "--pipe #request: the buffer settings are checked against each other and those already kept" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    # the default read is 1024 bytes (256 frames): setbufsize 64 alone would end glava at the reload
    command_run '#request setbufsize 64' '#request setsamplesize 256' '#request setbufsize 64' \
        '#request setbufscale 128' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c -- '--pipe: #request setbufsize 64: setsamplesize 1024' "$SANDBOX/glava.log")" = 1 ] \
        || { cat "$SANDBOX/glava.log"; return 1; }
    grep -qF -- '--pipe: #request setbufscale 128: setsamplesize 256 (64 frames) and setbufscale 128 must fit in setbufsize 64' \
        "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c '"event":"ready"' "$SANDBOX/status.jsonl")" -ge 2 ] || { cat "$SANDBOX/status.jsonl"; return 1; }
}

# a stage whose brightness is the #define LEVEL
level_module() {
    pipe_module
    printf '#define LEVEL 0.0\nout vec4 fragColor;\nvoid main() { fragColor = vec4(vec3(LEVEL), 1.0); }\n' \
        > "$USERDIR/pipe2/2.frag"
}

@test "--pipe #define changes a #define at the next #reload, which keeps the window and the audio" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    level_module
    PIPE_ARGS="--pipe=fg -v" run pipe_brightness $'#define LEVEL 1.0\n'
    (( output < 30 )) || { echo "changed without a reload: brightness $output"; cat "$SANDBOX/glava.log"; return 1; }
    rm -f "$SANDBOX/stdin.fifo" "$SANDBOX/shot.png"
    PIPE_ARGS="--pipe=fg -v" run pipe_brightness $'#define  LEVEL   1.0  \n#reload\n'
    (( output > 200 )) || { echo "brightness $output after #reload"; cat "$SANDBOX/glava.log"; return 1; }
    grep -q "Keeping the window" "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c "Using audio source" "$SANDBOX/glava.log")" = 1 ] || { echo "audio restarted:"; cat "$SANDBOX/glava.log"; return 1; }
    ! grep -q "restarting the audio\|window settings changed" "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe: a #define of 4000 characters, with a binding's default that long, works" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    level_module
    local ones line
    ones=$(printf ' * 1.0%.0s' {1..650}) # 3900 characters; the limit was 127, and 255 for a default
    line="#define LEVEL @lvl:(1.0$ones)"
    (( ${#line} > 3900 && ${#line} < 4096 )) || { echo "line of ${#line}"; return 1; }
    PIPE_ARGS="--pipe=fg --pipe=lvl:float -v" run pipe_brightness "$line"$'\n#reload\n'
    (( output > 200 )) || { echo "brightness $output after #reload"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe #undef: a #define goes back to its -D value, or the module's own" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    level_module
    PIPE_ARGS="--pipe=fg" run pipe_brightness $'#define LEVEL 1.0\n#define OTHER 1\n#undef LEVEL\n#reload\n'
    (( output < 30 )) || { echo "module's own: brightness $output"; cat "$SANDBOX/glava.log"; return 1; }
    # OTHER is kept, and no module reads it
    grep -q 'Warning: --define OTHER:' "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    ! grep -q 'define LEVEL' "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    rm -f "$SANDBOX/stdin.fifo" "$SANDBOX/shot.png"
    PIPE_ARGS="--pipe=fg -D LEVEL=1.0" run pipe_brightness $'#define LEVEL 0.0\n#undef  LEVEL \n#undef LEVEL\n#reload\n'
    (( output > 200 )) || { echo "-D: brightness $output"; cat "$SANDBOX/glava.log"; return 1; }
    ! grep -q -- '--pipe: #undef' "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe #undef stops the warnings of a define only the module before had; a bad name only warns" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command_run '#define NBARS_X 3' '#reload' '#undef 1X' '#undef' '#undef A B' '#undef NBARS_X' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c '"event":"reload"' "$SANDBOX/status.jsonl")" = 2 ] || { cat "$SANDBOX/status.jsonl"; return 1; }
    [ "$(grep -c 'Warning: --define NBARS_X' "$SANDBOX/glava.log")" = 1 ] || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c -- '--pipe: #undef takes one NAME' "$SANDBOX/glava.log")" = 3 ] || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe #reload ID: the reload and reload_failed events give the ID, the last of several; plain ones have none" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    command_run '#reload' '#reload 7' $'#reload 8\n#reload look-9.a_b:c\n#reload' '#define BAR_WIDTH abc' '#reload 10' \
        USR1 '#request setdecorated false' '#reload  12 ' "#reload $(printf 'x%.0s' {1..65})" '#reload a"b' '#reload a b'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    run grep '"event":"reload' "$SANDBOX/status.jsonl"
    [ "$output" = '{"event":"reload"}
{"event":"reload","id":"7"}
{"event":"reload","id":"look-9.a_b:c"}
{"event":"reload_failed","id":"10"}
{"event":"reload"}
{"event":"reload","id":"12"}' ] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c -- '--pipe: #reload takes at most an ID' "$SANDBOX/glava.log")" = 3 ] || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "a reload makes a new window only when the window settings changed, and restarts audio only for its own" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    "$GLAVA" --copy-config >/dev/null
    local rc=$USERDIR/rc.glsl
    command_run USR1 "SH:echo '#request setdecorated false' >> '$rc'" "SH:echo '#request settitle \"Other\"' >> '$rc'" '#reload' \
        "SH:echo '#request setsamplerate 44100' >> '$rc'" '#reload' '#reload extra words' '#define 1X 2' '#define' \
        '#define X'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    # USR1: same settings; the decorations: a new window; the sample rate: the same window, audio restarted
    [ "$(grep -c "Keeping the window" "$SANDBOX/glava.log")" = 2 ] || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c "The window settings changed" "$SANDBOX/glava.log")" = 1 ] || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c "restarting the audio input" "$SANDBOX/glava.log")" = 1 ] || { cat "$SANDBOX/glava.log"; return 1; }
    grep -q "Other" "$SANDBOX/xwininfo" || { cat "$SANDBOX/xwininfo"; return 1; }
    [ "$(grep -c '"event":"reload"' "$SANDBOX/status.jsonl")" = 3 ] || { cat "$SANDBOX/status.jsonl"; return 1; }
    grep -qF -- '--pipe: #reload takes at most an ID (up to 64 letters, digits and "._:-"): "#reload extra words"' "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c -- '--pipe: #define needs a NAME' "$SANDBOX/glava.log")" = 2 ] || { cat "$SANDBOX/glava.log"; return 1; }
}

# palette_shot ARGS...: a module that paints palette_color(x, x, x) across a 200x100 window (x from 0 at the left to
# 1 at the right), run with ARGS on Xvfb; prints the colors at x = 0.05, 0.5 and 0.95 as R,G,B, for a screenshot once
# it draws and another about a second later (one line each); PALETTE_SHOTS screenshots PALETTE_GAP seconds apart, and
# with PALETTE_RELOAD a SIGUSR1 reload after the first, the next shot once it draws again; PALETTE_BEFORE seconds
# before the first
palette_shot() {
    need_shots
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/pal"
    cat > "$USERDIR/pal/1.frag" <<'GLSL'
#request uniform "screen" screen
uniform ivec2 screen;
#define COLOR_MODE HEIGHT
#define PALETTE #ff0000, #00ff00, #0000ff
#define PALETTE_PERIOD 30
#include ":util/palette.glsl"
out vec4 fragColor;
void main() {
    float x = gl_FragCoord.x / float(screen.x);
    fragColor = palette_color(x, x, x);
}
GLSL
    printf -v args '%q ' "$@"
    cat > "$SANDBOX/pal.sh" <<SH
GLAVA_WM_WAIT=0 timeout 30 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 100' -r 'setidle 0' \
    -r 'setprintframes true' -m pal $args > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
if wait_frames "$SANDBOX/glava.log" 2 \$glava; then
    sleep ${PALETTE_BEFORE:-0}
    shoot "$SANDBOX/shot1.png"
    if [ -n "${PALETTE_RELOAD:-}" ]; then
        frames=\$(grep -c 'FPS: ' "$SANDBOX/glava.log")
        # to glava itself: GNU timeout dies of it (no reload), and uutils' then ignores TERM and its own limit
        kill -USR1 \$(pgrep -P \$glava -x glava)
        wait_frames "$SANDBOX/glava.log" \$((frames + 2)) \$glava
    fi
    for n in \$(seq 2 ${PALETTE_SHOTS:-2}); do
        sleep ${PALETTE_GAP:-1.2}
        shoot "$SANDBOX/shot\$n.png"
    done
fi
kill \$glava 2>/dev/null
wait
SH
    xvfb_run 320x240x24 bash "$SANDBOX/pal.sh" > /dev/null 2>&1
    local shots=() n
    for n in $(seq 1 "${PALETTE_SHOTS:-2}"); do shots+=("$SANDBOX/shot$n.png"); done
    [ -f "${shots[-1]}" ] || { cat "$SANDBOX/glava.log"; return 1; }
    python3 -I - "${shots[@]}" <<'PY'
import sys
from PIL import Image
for f in sys.argv[1:]:
    im = Image.open(f).convert("RGB")
    print(" ".join("%d,%d,%d" % im.getpixel((x, 50)) for x in (10, 100, 190)))
PY
}

# near R,G,B COLOR: each channel of COLOR within 40 of R, G and B
near() {
    local IFS=,
    local -a want=($1) got=($2)
    for c in 0 1 2; do
        (( ${got[c]} - ${want[c]} <= 40 && ${want[c]} - ${got[c]} <= 40 )) || return 1
    done
}

@test "palette: HEIGHT, SPECTRUM and LEVEL run through the PALETTE stops in order" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    for mode in HEIGHT SPECTRUM LEVEL; do
        run palette_shot -D COLOR_MODE=$mode
        [ "$status" = 0 ] || { echo "$output"; return 1; }
        read -r left middle right <<< "${lines[0]}"
        near 230,13,0 "$left" && near 0,255,0 "$middle" && near 0,13,230 "$right" \
            || { echo "$mode: $output"; return 1; }
    done
}

@test "palette: one color, and -D PALETTE with five stops at even spacing" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    run palette_shot -D 'PALETTE=#ffffff'
    read -r left middle right <<< "${lines[0]}"
    near 255,255,255 "$left" && near 255,255,255 "$right" || { echo "$output"; return 1; }
    run palette_shot -D 'PALETTE=#000000, #ffffff, #000000, #ffffff, #000000'
    read -r left middle right <<< "${lines[0]}"
    # stops at 0, 0.25, 0.5, 0.75 and 1: x = 0.05 is a fifth of the way to white, 0.5 the black stop, 0.95 four
    # fifths of the way from white back to black
    near 51,51,51 "$left" && near 0,0,0 "$middle" && near 51,51,51 "$right" || { echo "$output"; return 1; }
}

@test "palette: CYCLE moves every pixel through the palette over PALETTE_PERIOD, HUE turns the gradient" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    run palette_shot -D COLOR_MODE=CYCLE -D PALETTE_PERIOD=3
    [ "$status" = 0 ] || { echo "$output"; return 1; }
    read -r l1 m1 r1 <<< "${lines[0]}"
    read -r l2 m2 r2 <<< "${lines[1]}"
    # one color across the window, and a different one a second later
    [ "$l1" = "$r1" ] && [ "$l2" = "$r2" ] && [ "$l1" != "$l2" ] || { echo "$output"; return 1; }
    run palette_shot -D COLOR_MODE=HUE -D PALETTE_PERIOD=3
    read -r l1 m1 r1 <<< "${lines[0]}"
    read -r l2 m2 r2 <<< "${lines[1]}"
    [ "$l1" != "$r1" ] && [ "$l1" != "$l2" ] || { echo "$output"; return 1; }
}

@test "palette: CYCLE runs on smoothly where time wraps, for a period that does not divide timecycle" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    # time wraps every half second; a phase from time alone would stay under 0.125 of the 4 s period (dark grey)
    PALETTE_SHOTS=5 PALETTE_GAP=0.8 run palette_shot -D COLOR_MODE=CYCLE -D 'PALETTE=#000000, #ffffff' \
        -D PALETTE_PERIOD=4 -r 'timecycle 0.5'
    [ "$status" = 0 ] || { echo "$output"; return 1; }
    local line l max=0
    for line in "${lines[@]}"; do
        read -r l _ <<< "$line"
        (( ${l%%,*} > max )) && max=${l%%,*}
    done
    (( max > 150 )) || { echo "brightest $max: $output"; return 1; }
}

@test "palette: FLOW moves SPECTRUM's colors along, PULSE takes the bass from the first color to the last" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    PALETTE_SHOTS=3 PALETTE_GAP=0.5 run palette_shot -D COLOR_MODE=FLOW -D PALETTE_PERIOD=3.7
    [ "$status" = 0 ] || { echo "$output"; return 1; }
    local l m r
    [ "${lines[0]}" != "${lines[1]}" ] && [ "${lines[1]}" != "${lines[2]}" ] || { echo "no flow: $output"; return 1; }
    run palette_shot -D COLOR_MODE=PULSE
    [ "$status" = 0 ] || { echo "$output"; return 1; }
    read -r l m r <<< "${lines[0]}"
    [ "$l" = "$m" ] && [ "$m" = "$r" ] || { echo "not one color: $output"; return 1; }
    # the modules' own bass: full on a 80 Hz tone, none on silence
    local level
    for level in 0.5 0; do
        SHOT_MODULE=radial SHOT_FREQ=80 SHOT_GEOMETRY="200 200" SHOT_SCREEN=320x240x24 SHOT_PIXEL="100 20" \
            run gain_shot $level -D COLOR_MODE=PULSE -D "PALETTE=#ff0000, #00ff00" -D C_RADIUS=80 -D C_LINE=4 -D "OUTLINE=palette_color(0.0, 0.0, 0.0)"
        if [ $level = 0 ]; then near 255,0,0 "$output"; else near 0,255,0 "$output"; fi || { echo "level $level: $output"; return 1; }
    done
}

@test "palette: DRIFT eases every pixel to a new vivid color each period, or with DRIFT_STOPS 1 to a PALETTE stop" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    PALETTE_SHOTS=3 PALETTE_GAP=0.7 run palette_shot -D COLOR_MODE=DRIFT -D PALETTE_PERIOD=0.5
    [ "$status" = 0 ] || { echo "$output"; return 1; }
    local line l m r c lo hi vivid=0 seen=()
    for line in "${lines[@]}"; do
        read -r l m r <<< "$line"
        # one color across the window, vivid (a bright channel, and no grey), though halfway between two it can be dull
        [ "$l" = "$r" ] || { echo "not one color: $output"; return 1; }
        IFS=, read -r -a c <<< "$l"
        lo=$(printf '%s\n' "${c[@]}" | sort -n | head -1)
        hi=$(printf '%s\n' "${c[@]}" | sort -n | tail -1)
        (( hi <= 180 || hi - lo <= 60 )) || vivid=1
        seen+=("$l")
    done
    (( vivid )) || { echo "not vivid: $output"; return 1; }
    [ "${seen[0]}" != "${seen[1]}" ] && [ "${seen[1]}" != "${seen[2]}" ] || { echo "no drift: $output"; return 1; }
    # a long period: the first period's stop, still unmixed
    run palette_shot -D COLOR_MODE=DRIFT -D DRIFT_STOPS=1 -D PALETTE_PERIOD=1000
    [ "$status" = 0 ] || { echo "$output"; return 1; }
    read -r l m r <<< "${lines[0]}"
    { near 255,0,0 "$l" || near 0,255,0 "$l" || near 0,0,255 "$l"; } && [ "$l" = "$r" ] \
        || { echo "not a stop: $output"; return 1; }
}

@test "a soft reload keeps the measured bands: a steady tone is no new beat" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    # red: a beat since the (re)load, kept through the frame before; green: the bass
    BANDS_RELOAD=1 BANDS_SHADER='#request uniform "beat" beat
uniform float beat;
#request uniform "bass" bass
uniform float bass;
#request uniform "last" last
uniform sampler2D last;
out vec4 fragColor;
void main() { fragColor = vec4(max(beat, texelFetch(last, ivec2(gl_FragCoord.xy), 0).r), bass, 0, 1); }' run bands_shot 80
    near 255,255,0 "${lines[0]}" || { echo "the tone's start is a beat: $output"; cat "$SANDBOX/glava.log"; return 1; }
    near 0,255,0 "${lines[1]}" || { echo "after the reload: $output"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "palette: a reload keeps the clock, so CYCLE goes on from where it was" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    # black to white and back over 20 s: a reload that restarted the clock would show black again
    PALETTE_BEFORE=4 PALETTE_RELOAD=1 PALETTE_GAP=0 run palette_shot -D COLOR_MODE=CYCLE -D 'PALETTE=#000000, #ffffff' \
        -D PALETTE_PERIOD=20 -r 'setprintframes true'
    [ "$status" = 0 ] || { echo "$output"; return 1; }
    read -r l1 _ <<< "${lines[0]}"
    read -r l2 _ <<< "${lines[1]}"
    # about 4 s in (a fifth of the way, mid grey): the reload must not take it back to black
    (( ${l1%%,*} > 60 && ${l2%%,*} >= ${l1%%,*} )) || { echo "before ${l1} after ${l2}"; return 1; }
}

@test "every gallery preset passes --check --strict" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    local f name args cfg
    for f in "$SRCDIR"/presets/*.preset "$SRCDIR"/presets/*/preset; do
        if [[ ${f##*/} == preset ]]; then name=${f%/preset}; cfg=(--config-dir "${f%/preset}"); else name=${f%.preset}; cfg=(); fi
        name=${name##*/}
        mapfile -d '' args < <("$SRCDIR/examples/gallery.sh" --args "$name")
        run xvfb_run 320x240x24 env GLAVA_WM_WAIT=0 "$GLAVA" --check --strict "${cfg[@]}" "${args[@]}"
        [ "$status" -eq 0 ] || { echo "$name: $output"; return 1; }
    done
}

@test "the gallery's generated signal lights the bars" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    mkfifo "$SANDBOX/signal.fifo"
    cat > "$SANDBOX/signal.sh" <<SH
"$SRCDIR/examples/gallery.sh" --signal "$SANDBOX/signal.fifo" 22050 &
signal=\$!
GLAVA_WM_WAIT=0 timeout 30 "$GLAVA" -a fifo -s "$SANDBOX/signal.fifo" -r 'setgeometry 0 0 400 200' -r 'setidle 0' \
    -r 'setprintframes true' -m bars > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
wait_frames "$SANDBOX/glava.log" 3 \$glava && shoot "$SANDBOX/shot.png"
kill \$glava \$signal 2>/dev/null
wait
SH
    xvfb_run 440x300x24 bash "$SANDBOX/signal.sh"
    [ -f "$SANDBOX/shot.png" ] || { cat "$SANDBOX/glava.log"; return 1; }
    run lit_columns 400
    [ "$output" != none ] || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "--pipe #request: another request applies at the next #reload: mod switches the module in the same window" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    "$GLAVA" --copy-config >/dev/null
    command_run '#request mod radial' '#request setsamplerate 0x' '#reload' USR1 '#request setopacity none' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    # nothing changes until the reload; then radial, kept by the USR1 reload after it too
    [ "$(grep -c "Loading module: 'radial'" "$SANDBOX/glava.log")" = 3 ] || { cat "$SANDBOX/glava.log"; return 1; }
    grep -qF -- '--pipe: #request setsamplerate: argument 1 is not int: "0x"' "$SANDBOX/glava.log" \
        || { cat "$SANDBOX/glava.log"; return 1; }
    # mod and the USR1: the same window; setopacity makes the window, so a new one
    [ "$(grep -c "Keeping the window" "$SANDBOX/glava.log")" = 2 ] || { cat "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c "The window settings changed" "$SANDBOX/glava.log")" = 1 ] || { cat "$SANDBOX/glava.log"; return 1; }
}

# The color of a stage drawing vec4(bass, mid, high, 1) after two seconds of a FREQ Hz tone on the FIFO, as R,G,B
bands_shot() {
    need_shots
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/bands"
    cat > "$USERDIR/bands/1.frag" <<'GLSL'
#request uniform "bass" bass
uniform float bass;
#request uniform "mid" mid
uniform float mid;
#request uniform "high" high
uniform float high;
out vec4 fragColor;
void main() { fragColor = vec4(bass, mid, high, 1.0); }
GLSL
    [ -z "${BANDS_SHADER-}" ] || printf '%s\n' "$BANDS_SHADER" > "$USERDIR/bands/1.frag"
    # a pass that reads `last` needs one after it
    [ -z "${BANDS_SHADER-}" ] || printf '%s\n' '#request uniform "prev" prev' 'uniform sampler2D prev;' 'out vec4 fragColor;' \
        'void main() { fragColor = texelFetch(prev, ivec2(gl_FragCoord.xy), 0); }' > "$USERDIR/bands/2.frag"
    cat > "$SANDBOX/bands.sh" <<SH
timeout 30 python3 -I -c '
import math, os, struct, time
fd = os.open("$SANDBOX/audio.fifo", os.O_WRONLY)
rate, n, t = 44100, 441, 0
start = time.time()
try:
    while time.time() < start + 25:
        frames = []
        for i in range(n):
            v = int(16000 * math.sin(2 * math.pi * $1 * (t + i) / rate))
            frames.append(struct.pack("<hh", v, v))
        os.write(fd, b"".join(frames))
        t += n
        time.sleep(max(0, start + t / rate - time.time()))
except BrokenPipeError:
    pass
' &
writer=\$!
GLAVA_WM_WAIT=0 timeout 30 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setsamplerate 44100' -r 'setidle 0' \
    -r 'setgeometry 0 0 100 100' -r 'setprintframes true' -m bands > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
wait_frames "$SANDBOX/glava.log" 2 \$glava && sleep 2 && shoot "$SANDBOX/shot.png"
if [ -n "${BANDS_RELOAD-}" ]; then pkill -USR1 -P \$glava; sleep 2; shoot "$SANDBOX/after.png"; fi
kill \$glava \$writer 2>/dev/null
wait
SH
    xvfb_run 200x200x24 bash "$SANDBOX/bands.sh" > /dev/null 2>&1
    [ -f "$SANDBOX/shot.png" ] || { cat "$SANDBOX/glava.log"; return 1; }
    python3 -I - "$SANDBOX/shot.png" ${BANDS_RELOAD:+"$SANDBOX/after.png"} <<'PY'
import sys
from PIL import Image
for shot in sys.argv[1:]:
    print("%d,%d,%d" % Image.open(shot).convert("RGB").getpixel((50, 50)))
PY
}

@test "bands: the bass, mid and high uniforms follow a tone's frequency" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    run bands_shot 60
    near 255,0,0 "${lines[0]}" || { echo "60 Hz: $output"; cat "$SANDBOX/glava.log"; return 1; }
    run bands_shot 800
    near 0,255,0 "${lines[0]}" || { echo "800 Hz: $output"; return 1; }
    run bands_shot 5000
    near 0,0,255 "${lines[0]}" || { echo "5 kHz: $output"; return 1; }
}

# The peak of a 440 Hz tone at AMP (0 to 1) on the FIFO after three seconds, as glava's audio texture holds it
# (0-255, from a stage drawing the peak over 256 samples), run with ARGS. SHOT_MODULE (gain), SHOT_GEOMETRY
# ("100 100"), SHOT_SCREEN (the Xvfb screen, 200x200x24) and SHOT_PIXEL ("50 50", printed as R,G,B when set; "bbox"
# prints the box around the lit pixels, x0 y0 x1 y1; "sum" its total brightness) run another module instead. SHOT_TONE
# (25) stops the tone after that many seconds (silence follows), SHOT_FREQ (440) is its pitch in Hz; SHOT_WAIT (3) is the seconds from glava's second
# frame to the shot
gain_shot() {
    need_shots
    local amp=$1; shift
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/gain"
    cat > "$USERDIR/gain/1.frag" <<'GLSL'
#request uniform "audio_l" audio_l
#request transform audio_l "wrange"
uniform sampler1D audio_l;
out vec4 fragColor;
void main() {
    float peak = 0.0;
    for (int i = 0; i < 256; ++i)
        peak = max(peak, abs(texture(audio_l, (float(i) + 0.5) / 256.0).r - 0.5) * 2.0);
    fragColor = vec4(vec3(peak), 1.0);
}
GLSL
    local args=
    (( $# )) && printf -v args '%q ' "$@"
    cat > "$SANDBOX/gain.sh" <<SH
timeout 30 python3 -I -c '
import math, os, struct, time
fd = os.open("$SANDBOX/audio.fifo", os.O_WRONLY)
rate, n, t = 44100, 441, 0
start = time.time()
try:
    while time.time() < start + 25:
        frames = []
        for i in range(n):
            v = int(32767 * $amp * math.sin(2 * math.pi * ${SHOT_FREQ:-440} * (t + i) / rate)) if t < rate * ${SHOT_TONE:-25} else 0
            frames.append(struct.pack("<hh", v, int(v * ${SHOT_RIGHT:-1})))
        os.write(fd, b"".join(frames))
        t += n
        time.sleep(max(0, start + t / rate - time.time()))
except BrokenPipeError:
    pass
' &
writer=\$!
GLAVA_WM_WAIT=0 timeout 30 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setsamplerate 44100' -r 'setidle 0' \
    -r 'setgeometry 0 0 ${SHOT_GEOMETRY:-100 100}' -r 'setprintframes true' -m ${SHOT_MODULE:-gain} $args > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
wait_frames "$SANDBOX/glava.log" 2 \$glava && sleep ${SHOT_WAIT:-3} && shoot "$SANDBOX/shot.png"
kill \$glava \$writer 2>/dev/null
wait
SH
    xvfb_run "${SHOT_SCREEN:-200x200x24}" bash "$SANDBOX/gain.sh" > /dev/null 2>&1
    [ -f "$SANDBOX/shot.png" ] || { cat "$SANDBOX/glava.log"; return 1; }
    python3 -I - "$SANDBOX/shot.png" ${SHOT_PIXEL:-} <<'PY'
import sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
if len(sys.argv) > 2 and sys.argv[2] == "sum":
    # the image's total brightness, R + G + B over every pixel
    from PIL import ImageStat
    print(int(sum(ImageStat.Stat(img).sum)))
elif len(sys.argv) > 2 and sys.argv[2] == "bbox":
    # the box around the lit pixels (any channel above 60): x0 y0 x1 y1
    print(*(img.point(lambda v: 255 if v > 60 else 0).convert("L").getbbox() or (0, 0, 0, 0)))
elif len(sys.argv) > 2:
    print("%d,%d,%d" % img.getpixel((int(sys.argv[2]), int(sys.argv[3]))))
else:
    print(img.getpixel((50, 50))[0])
PY
}

@test "CENTER fills the inside of the ring in halo, radial and circle, NONE leaves it empty; radial's PARTICLES and SMOKE light the outside" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    # lit IN-FROM IN-TO OUT-FROM: pixels lit between two distances from the middle, and past a third
    lit() {
        python3 -I - "$SANDBOX/shot.png" "$@" <<'PY'
import math, sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
lo, hi, past = map(float, sys.argv[2:])
inside = outside = 0
for y in range(400):
    for x in range(400):
        if max(img.getpixel((x, y))) > 25:
            d = math.hypot(x - 200, y - 200)
            if lo <= d <= hi: inside += 1
            if d >= past: outside += 1
print(inside, outside)
PY
    }
    local m c got base
    for m in halo radial circle; do
        for c in NONE ORB WAVE SCOPE MIST SPARKS MINIBARS; do
            SHOT_MODULE=$m SHOT_GEOMETRY="400 400" SHOT_SCREEN=640x480x24 SHOT_FREQ=80 SHOT_PIXEL="0 0" \
                run gain_shot 0.5 -D BLOOM=0 -D CENTER=$c -D PALETTE=#ffffff -D C_RADIUS=128 $([ $m = halo ] && echo "-D SMOKE=0 -D FIT=0")
            [ "$status" -eq 0 ] || { echo "$m $c: $output"; return 1; }
            got=$(lit 0 112 190); got=${got% *}
            if [ $c = NONE ]; then (( got == 0 )); else (( got > 100 )); fi || { echo "$m CENTER $c: $got lit inside"; return 1; }
        done
    done
    local set
    for set in "" "-D PARTICLES=4" "-D SMOKE=100"; do
        SHOT_MODULE=radial SHOT_GEOMETRY="400 400" SHOT_SCREEN=640x480x24 SHOT_FREQ=80 SHOT_PIXEL="0 0" \
            run gain_shot 0.5 -D AMPLIFY=40 -D C_RADIUS=70 -D PALETTE=#ffffff -D PARTICLE_GAIN=100 $set
        got=$(lit 0 1 125); got=${got#* }
        if [ -z "$set" ]; then base=$got; else (( got > base + 50 )) || { echo "radial $set: $got lit outside, $base without"; return 1; }; fi
    done
}

@test "BASS_SWELL: bars, graph, wave and radial draw taller with the bass; 0 as before" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    local m a b
    for m in bars graph radial; do
        local opts=()
        [ $m = radial ] && opts=(-D C_RADIUS=40 -D AMPLIFY=80)
        [ $m = radial ] || opts=(-D AMPLIFY=100 -D VSCALE=100)
        SHOT_MODULE=$m SHOT_GEOMETRY="300 300" SHOT_SCREEN=320x320x24 SHOT_FREQ=80 SHOT_PIXEL=sum run gain_shot 0.3 "${opts[@]}" -D PALETTE=#ffffff
        a=$output
        SHOT_MODULE=$m SHOT_GEOMETRY="300 300" SHOT_SCREEN=320x320x24 SHOT_FREQ=80 SHOT_PIXEL=sum run gain_shot 0.3 "${opts[@]}" -D PALETTE=#ffffff -D BASS_SWELL=1
        b=$output
        (( b > a * 11 / 10 )) || { echo "$m: $a, with BASS_SWELL $b"; return 1; }
    done
    # the wave: the height of the box round it
    local x0 y0 x1 y1
    for m in 0 1; do
        SHOT_MODULE=wave SHOT_GEOMETRY="300 300" SHOT_SCREEN=320x320x24 SHOT_FREQ=80 SHOT_PIXEL=bbox \
            run gain_shot 0.3 -D AMPLIFY=200 -D PALETTE=#ffffff -D BASS_SWELL=$m
        read -r x0 y0 x1 y1 <<< "$output"
        if (( m )); then b=$((y1 - y0)); else a=$((y1 - y0)); fi
    done
    (( a > 20 && b > a * 13 / 10 )) || { echo "wave: $a high, with BASS_SWELL $b"; return 1; }
}

@test "wave_l, wave_r: a channel's samples as captured, beside an FFT of the same channel in the same stage" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/waves"
    cat > "$USERDIR/waves/1.frag" <<'GLSL'
#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;
#request uniform "wave_l" wave_l
uniform sampler1D wave_l;
#request uniform "wave_r" wave_r
uniform sampler1D wave_r;
out vec4 fragment;
void main() {
    float l = 0.0, r = 0.0, f = 0.0;
    for (int i = 0; i < 256; ++i) {
        float x = (float(i) + 0.5) / 256.0;
        l = max(l, abs(texture(wave_l, x).r - 0.5) * 2.0);
        r = max(r, abs(texture(wave_r, x).r - 0.5) * 2.0);
        f = max(f, texture(audio_l, x).r);
    }
    /* the first sample in blue's place would be 0: it starts on a rise through zero */
    fragment = vec4(l, r, f > 0.05 && abs(texture(wave_l, 0.0).r - 0.5) < 0.1 ? 1.0 : 0.0, 1.0);
}
GLSL
    SHOT_MODULE=waves SHOT_RIGHT=0.5 SHOT_PIXEL="50 50" run gain_shot 0.8
    local r g b
    IFS=, read -r r g b <<< "$output"
    (( r > 190 && r < 215 && g > 90 && g < 115 && b > 250 )) || { echo "left, right, spectrum and start: $output"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "a module that binds audio_r before audio_l shows each channel as its own" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/order"
    # red: the left spectrum's peak, green: the right's; only the left has a tone. At 20 FPS every frame has new audio
    # (the averaging pass runs only then)
    local order first second
    for order in "l r" "r l"; do
        read -r first second <<< "$order"
        cat > "$USERDIR/order/1.frag" <<GLSL
#request uniform "audio_$first" audio_$first
#request transform audio_$first "fft"
uniform sampler1D audio_$first;
#request uniform "audio_$second" audio_$second
#request transform audio_$second "fft"
uniform sampler1D audio_$second;
out vec4 fragment;
void main() {
    float l = 0.0, r = 0.0;
    for (int i = 0; i < 256; ++i) {
        float x = (float(i) + 0.5) / 256.0;
        l = max(l, texture(audio_l, x).r);
        r = max(r, texture(audio_r, x).r);
    }
    fragment = vec4(step(0.05, l), step(0.05, r), 0.0, 1.0);
}
GLSL
        rm -f "$SANDBOX/shot.png"
        SHOT_MODULE=order SHOT_RIGHT=0 SHOT_PIXEL="50 50" run gain_shot 0.8 -r 'setframerate 20'
        [ "$output" = 255,0,0 ] || { echo "audio_$first first: $output (want 255,0,0)"; cat "$SANDBOX/glava.log"; return 1; }
    done
}

@test "bars' DIRECTION: the low frequencies are in the middle with 0, at the edges with 1" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    local dir
    for dir in 0 1; do
        SHOT_MODULE=bars SHOT_GEOMETRY="200 200" SHOT_FREQ=80 SHOT_PIXEL=bbox run gain_shot 0.5 -D DIRECTION=$dir
        [ "$status" -eq 0 ] || { echo "$output"; return 1; }
        # lit pixels well above the bottom: how many in the middle half, how many in the outer two quarters
        run python3 -I -c '
import sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
mid = edge = 0
for y in range(150):
    for x in range(200):
        if max(img.getpixel((x, y))) > 60:
            if 50 <= x < 150: mid += 1
            else: edge += 1
print(mid, edge)' "$SANDBOX/shot.png"
        local mid=${output% *} edge=${output#* }
        if (( dir )); then (( edge > 100 && mid < edge / 10 )); else (( mid > 100 && edge < mid / 10 )); fi \
            || { echo "DIRECTION $dir: middle, edges: $output"; return 1; }
    done
}

@test "setfocused false: the window asks the window manager not to focus it (a user time of 0); true does not" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    command -v xprop >/dev/null || skip "needs xprop"
    local f
    for f in false true; do
        COMMAND_GEOMETRY="-r setfocused\\ $f" command_run \
            "SH:xprop -id \$(sed -n 's/.*\"window\":\"\([^\"]*\)\".*/\\1/p' '$SANDBOX/status.jsonl' | tail -n 1) _NET_WM_USER_TIME > '$SANDBOX/time.$f' 2>&1"
        command rm -f "$SANDBOX/stdin.fifo"
    done
    grep -q '= 0$' "$SANDBOX/time.false" || { cat "$SANDBOX/time.false" "$SANDBOX/glava.log"; return 1; }
    grep -q 'not found' "$SANDBOX/time.true" || { cat "$SANDBOX/time.true"; return 1; }
}

# window_prop FILE PROPERTY GLAVA_ARGS: PROPERTY of glava's window, as xprop prints it, to FILE. GLAVA_ARGS as shell words
window_prop() {
    COMMAND_GEOMETRY=$3 command_run \
        "SH:xprop -id \$(sed -n 's/.*\"window\":\"\([^\"]*\)\".*/\\1/p' '$SANDBOX/status.jsonl' | tail -n 1) $2 > '$1' 2>&1"
    command rm -f "$SANDBOX/stdin.fifo"
}

@test "setgeometry: the window manager is asked to keep a position the user chose, not the one rc.glsl ships" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    command -v xprop >/dev/null || skip "needs xprop"
    # the shipped values are known to render.c (geometry_shipped)
    grep -qx '#request setgeometry 0 0 800 600' "$SRCDIR/shaders/glava/rc.glsl"
    window_prop "$SANDBOX/shipped" WM_NORMAL_HINTS ""
    window_prop "$SANDBOX/given" WM_NORMAL_HINTS "-r 'setgeometry 30 40 200 150'"
    # given with -r, the shipped values are the user's choice too; so is a monitor
    window_prop "$SANDBOX/same" WM_NORMAL_HINTS "-r 'setgeometry 0 0 800 600'"
    window_prop "$SANDBOX/monitor" WM_NORMAL_HINTS "--monitor=0"
    cat "$SANDBOX"/{shipped,given,same,monitor}
    run grep -c 'user specified location' "$SANDBOX/shipped"
    [ "$output" = 0 ]
    grep -q 'user specified location: 30, 40' "$SANDBOX/given"
    grep -q 'user specified size: 200 by 150' "$SANDBOX/given"
    grep -q 'user specified location: 0, 0' "$SANDBOX/same"
    grep -q 'user specified location: 0, 0' "$SANDBOX/monitor"
}

@test "the window's visual has no multisampling, which GLava does not draw with" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    command -v glxinfo >/dev/null || skip "needs glxinfo"
    COMMAND_GEOMETRY="-r 'setopacity none' -r 'setgeometry 10 20 200 150'" command_run "SH:glxinfo -t > '$SANDBOX/visuals'"
    local id
    id=$(awk '/Visual:/ { print $2 }' "$SANDBOX/xwininfo")
    [ -n "$id" ]
    # the columns before the caveat: samples, sample buffers. The display must offer more, or this shows nothing
    awk '/^0x/ && $(NF-3) > 0 { n++ } END { exit !n }' "$SANDBOX/visuals" || skip "no multisampled visuals here"
    run awk -v id="$id" '$1 == id { print $(NF-3), $(NF-2) }' "$SANDBOX/visuals"
    [ "$output" = "0 0" ] || { echo "$id: $output"; return 1; }
}

@test "a window on the desktop, or one clicks pass through, does not take the keyboard; others do" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    command -v xprop >/dev/null || skip "needs xprop"
    window_prop "$SANDBOX/normal" WM_HINTS "-r 'setxwintype normal'"
    window_prop "$SANDBOX/desktop" WM_HINTS "-r 'setxwintype desktop'"
    window_prop "$SANDBOX/below" WM_HINTS "-r 'addxwinstate below'"
    window_prop "$SANDBOX/through" WM_HINTS "-r 'setclickthrough true'"
    head "$SANDBOX"/{normal,desktop,below,through}
    grep -q 'accepts input or input focus: True' "$SANDBOX/normal"
    grep -q 'accepts input or input focus: False' "$SANDBOX/desktop"
    grep -q 'accepts input or input focus: False' "$SANDBOX/below"
    grep -q 'accepts input or input focus: False' "$SANDBOX/through"
}

@test "xfwm4 puts the window where setgeometry says, and leaves the keyboard off a desktop window" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display"
    command -v xfwm4 >/dev/null && command -v dbus-run-session >/dev/null && command -v xdotool >/dev/null \
        && command -v xwininfo >/dev/null || skip "needs xfwm4, dbus-run-session, xdotool and xwininfo (optional)"
    cat > "$SANDBOX/xfwm.sh" <<SH
export HOME="$SANDBOX/xfhome" XDG_RUNTIME_DIR="$SANDBOX/xfrun"
mkdir -p "\$HOME" "\$XDG_RUNTIME_DIR"; chmod 700 "\$XDG_RUNTIME_DIR"
xfwm4 --compositor=off > "$SANDBOX/xfwm.log" 2>&1 &
for _ in \$(seq 100); do xprop -root _NET_SUPPORTING_WM_CHECK 2>/dev/null | grep -q window && break; sleep 0.1; done
run_glava() { # LOG ARGS...
    local log=\$1; shift
    GLAVA_WM_WAIT=0 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setopacity none' -r 'setgeometry 300 200 200 150' "\$@" \\
        --print-window > "\$log" 2>"\$log.err" &
    for _ in \$(seq 150); do grep -q '^0x' "\$log" && break; sleep 0.1; done
    sleep 1
}
run_glava "$SANDBOX/placed" -r 'setdecorated false' -r 'setfocused true'
one=\$!
xwininfo -id "\$(head -n 1 "$SANDBOX/placed")" > "$SANDBOX/info"
# xfwm4 takes a second or two to focus it
for _ in \$(seq 100); do
    xdotool getwindowfocus > "$SANDBOX/focus" 2>/dev/null
    [ "\$(cat "$SANDBOX/focus")" = "\$((\$(head -n 1 "$SANDBOX/placed")))" ] && break
    sleep 0.1
done
# with the desktop window the only one left, the focus must not go to it
run_glava "$SANDBOX/desktop" -r 'setxwintype desktop'
kill \$one; wait \$one
sleep 3
xdotool getwindowfocus > "$SANDBOX/focus.desktop"
kill \$(jobs -p); wait
SH
    xvfb_run 640x480x24 dbus-run-session -- bash "$SANDBOX/xfwm.sh" > /dev/null 2>&1
    cat "$SANDBOX"/{info,placed,focus,desktop,focus.desktop,xfwm.log}
    grep -q 'Absolute upper-left X: *300$' "$SANDBOX/info"
    grep -q 'Absolute upper-left Y: *200$' "$SANDBOX/info"
    # the first window takes the focus, which shows that xfwm4 gives it here
    [ "$(cat "$SANDBOX/focus")" -eq $(($(head -n 1 "$SANDBOX/placed"))) ]
    [ "$(cat "$SANDBOX/focus.desktop")" -ne $(($(head -n 1 "$SANDBOX/desktop"))) ]
}

@test "MIRROR_YX: bars and graph grow from the left edge along the height, not up from the bottom" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    local m x0 y0 x1 y1
    for m in bars graph; do
        # x0 y0 x1 y1 of the lit pixels in a 200x200 window, under a 440 Hz tone
        SHOT_MODULE=$m SHOT_GEOMETRY="200 200" SHOT_PIXEL=bbox run gain_shot 0.5
        read -r x0 y0 x1 y1 <<< "$output"
        # up from the bottom, on both halves. A clean tone lights two narrow peaks, a stuttering one the whole
        # width, so the box is no sure width
        (( x0 < 80 && x1 > 120 && y1 >= 195 && y0 > 30 )) || { echo "$m: $output"; return 1; }
        SHOT_MODULE=$m SHOT_GEOMETRY="200 200" SHOT_PIXEL=bbox run gain_shot 0.5 -D MIRROR_YX=1
        read -r x0 y0 x1 y1 <<< "$output"
        # along the height, out from the left edge
        (( y0 < 80 && y1 > 120 && x0 <= 5 && x1 < 170 )) || { echo "$m MIRROR_YX: $output"; return 1; }
    done
}

@test "setavgframes and setavgwindow smooth without changing the height, on the GPU and the CPU" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/level"
    printf '%s\n' '#request uniform "audio_l" a' '#request transform a "fft"' 'uniform sampler1D a;' 'out vec4 fragment;' \
        'void main() { float m = 0.0; for (int i = 0; i < textureSize(a, 0); ++i) m = max(m, texelFetch(a, i, 0).r);' \
        '    fragment = vec4(vec3(m), 1.0); }' > "$USERDIR/level/1.frag"
    level() {
        SHOT_MODULE=level SHOT_PIXEL="50 50" gain_shot 0.02 -r 'setgravitystep 0.1' "$@" | cut -d, -f1
    }
    local want got opts
    want=$(level)
    (( want > 20 && want < 235 )) || { echo "default: $want, not measurable"; return 1; }
    for opts in "setavgframes 1" "setavgframes 2" "setavgframes 3" "setavgframes 16" "setavgwindow false" "setaccelfft false"; do
        got=$(level -r "$opts")
        (( got - want <= 6 && want - got <= 6 )) || { echo "$opts: $got, default $want"; return 1; }
    done
}

@test "radial: bars over particles keep their color, a translucent outline its alpha, 1 pixel bars and lines are drawn" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    # "wrong": a red whose green and blue were taken off by the brighter thing under it (an alpha above 1 did)
    color() {
        SHOT_MODULE=radial SHOT_FREQ=80 SHOT_GEOMETRY="300 300" SHOT_SCREEN=320x320x24 gain_shot 0.5 -D C_RADIUS=60 \
            -D 'COLOR=#cc3333' "$@" > /dev/null
        python3 -I - "$SANDBOX/shot.png" <<'PY'
import sys
from collections import Counter
from PIL import Image
im = Image.open(sys.argv[1]).convert("RGB")
px = [im.getpixel((x, y)) for x in range(300) for y in range(300)]
c = Counter(px)
print("bar", sum(n for p, n in c.items() if all(abs(a - b) < 4 for a, b in zip(p, (204, 51, 51)))),
      "wrong", sum(n for p, n in c.items() if p[0] > 190 and p[1] < 40), "lit", sum(n for p, n in c.items() if max(p) > 40))
PY
    }
    local out
    out=$(color -D PARTICLES=48 -D PARTICLE_SIZE=12 -D PALETTE=#ffffff)
    [[ $out =~ bar\ ([0-9]+)\ wrong\ ([0-9]+) ]]
    (( BASH_REMATCH[1] > 200 && BASH_REMATCH[2] == 0 )) || { echo "over particles: $out"; return 1; }
    out=$(color -D BAR_WIDTH=1 -D C_LINE=0)
    [[ $out =~ lit\ ([0-9]+) ]]
    (( BASH_REMATCH[1] > 100 )) || { echo "BAR_WIDTH=1: $out"; return 1; }
    out=$(color -D BAR_WIDTH=0 -D C_LINE=1 -D OUTLINE=#ffffff)
    [[ $out =~ lit\ ([0-9]+) ]]
    (( BASH_REMATCH[1] > 100 )) || { echo "C_LINE=1: $out"; return 1; }
    # half of white over black is 128; applied twice it was 64
    SHOT_MODULE=radial SHOT_GEOMETRY="300 300" SHOT_SCREEN=320x320x24 SHOT_PIXEL="150 90" run gain_shot 0 \
        -D C_RADIUS=60 -D C_LINE=20 -D OUTLINE=#ffffff80
    near 128,128,128 "${lines[0]}" || { echo "outline: $output"; return 1; }
}

@test "halo: an offset center keeps the ring's size while it fits, and half of it near an edge" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    width() {
        SHOT_MODULE=halo SHOT_GEOMETRY="600 200" SHOT_SCREEN=640x240x24 SHOT_PIXEL=bbox gain_shot 0 -D SMOKE=0 -D BLOOM=0 \
            -D CENTER=NONE -D PARTICLES=0 -D RING=#ffffff "$@" | awk '{ print $3 - $1 }'
    }
    local centered offset edge
    centered=$(width); offset=$(width -D CENTER_OFFSET_X=150); edge=$(width -D CENTER_OFFSET_X=290)
    echo "centered $centered, offset $offset, near the edge $edge"
    (( centered > 40 && offset - centered <= 2 && centered - offset <= 2 ))
    # the center is 10 pixels from the edge, so the edge cuts off most of one half
    (( edge > centered / 4 ))
}

@test "a channel bound in two stages is transformed once, and different transforms are warned about" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/twice" "$USERDIR/differ"
    # "wrange" maps -1..1 to 0..1: silence reads 0.5 (128), and read 0.75 where a second stage applied it again
    local m
    for m in twice differ; do
        printf '%s\n' '#request uniform "audio_l" a' '#request transform a "wrange"' 'uniform sampler1D a;' \
            'out vec4 fragment;' 'void main() { fragment = vec4(texelFetch(a, 9, 0).r, 0.0, 0.0, 1.0); }' > "$USERDIR/$m/1.frag"
        printf '%s\n' '#request uniform "prev" tex' 'uniform sampler2D tex;' '#request uniform "audio_l" a' \
            '#request transform a "wrange"' 'uniform sampler1D a;' 'out vec4 fragment;' \
            'void main() { fragment = vec4(texelFetch(tex, ivec2(gl_FragCoord.xy), 0).r, texelFetch(a, 9, 0).r, 0.0, 1.0); }' \
            > "$USERDIR/$m/2.frag"
    done
    # the second stage of "differ" asks for nothing more than the first, whose list is longer
    sed -i 's/^#request transform a "wrange"$/&\n#request transform a "wrange"/' "$USERDIR/differ/1.frag"
    SHOT_MODULE=twice SHOT_PIXEL="50 50" run gain_shot 0
    near 128,128,0 "${lines[0]}" || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
    run grep -c 'other transforms' "$SANDBOX/glava.log"
    [ "$output" = 0 ]
    SHOT_MODULE=differ SHOT_PIXEL="50 50" run gain_shot 0
    near 191,191,0 "${lines[0]}" || { echo "differ: $output"; cat "$SANDBOX/glava.log"; return 1; }
    grep -q "stage 2's \"a\" asks for other transforms" "$SANDBOX/glava.log" || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "a host program's locale with a decimal comma (a preloaded library) does not reach the configuration or the shaders" {
    command -v "${CC:-cc}" >/dev/null || skip "needs a C compiler for the locale shim"
    command -v localedef >/dev/null || skip "needs localedef"
    mkdir -p "$SANDBOX/locales"
    localedef -i de_DE -f UTF-8 "$SANDBOX/locales/de_DE.UTF-8" > /dev/null 2>&1 || true
    # glibc says whether it takes it; the printed number shows that the comma is on
    cat > "$SANDBOX/locale.c" <<'C'
#include <locale.h>
#include <stdio.h>
__attribute__((constructor)) static void host(void) {
    setlocale(LC_ALL, "de_DE.UTF-8");
    fprintf(stderr, "host number %.1f\n", 0.5);
}
C
    "${CC:-cc}" -shared -fPIC -o "$SANDBOX/locale.so" "$SANDBOX/locale.c" || skip "the locale shim does not build (optional)"
    local pre=$SANDBOX/locale.so asan
    # a sanitizer build wants its runtime first
    asan=$(ldd "$GLAVA" | awk '/libasan/ { print $3 }')
    run on_display env LOCPATH="$SANDBOX/locales" LD_PRELOAD="${asan:+$asan }$pre" timeout 60 "$GLAVA" "${AUDIO[@]}" --check -m bars \
        -r 'setsmoothfactor 0.03'
    [[ $output == *"host number 0,5"* ]] || skip "no de_DE locale here (optional)"
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
}

@test "vu_l, vu_r, peak_l, peak_r: a channel's VU level and held peak in dBFS, as captured (before setautogain)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/vuprobe"
    # red the VU level and green the peak, from -60 dBFS (0) to 0 (255); blue the right channel's VU
    cat > "$USERDIR/vuprobe/1.frag" <<'GLSL'
#request uniform "vu_l" vu_l
uniform float vu_l;
#request uniform "vu_r" vu_r
uniform float vu_r;
#request uniform "peak_l" peak_l
uniform float peak_l;
out vec4 fragColor;
void main() { fragColor = vec4(vec3(vu_l, peak_l, vu_r) / 60.0 + 1.0, 1.0); }
GLSL
    # a sine of amplitude 0.5 is -6.02 dBFS: (60 - 6.02) / 60 of 255 = 229
    SHOT_MODULE=vuprobe SHOT_PIXEL="50 50" run gain_shot 0.5
    near 229,229,229 "${lines[0]}" || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
    # setautogain scales the audio the modules draw, not the levels: still -6.02 dBFS
    SHOT_MODULE=vuprobe SHOT_PIXEL="50 50" run gain_shot 0.5 -r 'setautogain 0.95'
    near 229,229,229 "${lines[0]}" || { echo "with setautogain: $output"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "BLOOM: the last stage glows around what the module drew; 0 leaves the image as it was" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    # the 12-pixel gap between the two LED ladders (x 194 to 206) is empty without bloom
    local plain glow
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_SCREEN=640x480x24 SHOT_PIXEL="200 20" run gain_shot 0.5 -D STYLE=LEDS -D LAYOUT=SIDE -D VU_REFERENCE=-6.02 -D 'PALETTE=#00ff00'
    plain=${lines[0]}
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_SCREEN=640x480x24 SHOT_PIXEL="200 20" run gain_shot 0.5 -D STYLE=LEDS -D LAYOUT=SIDE -D VU_REFERENCE=-6.02 \
        -D 'PALETTE=#00ff00' -D BLOOM=100 -D BLOOM_REACT=0
    glow=${lines[0]}
    plain=${plain#*,} glow=${glow#*,}
    (( ${plain%,*} < 10 && ${glow%,*} > 40 )) || { echo "gap green: plain $plain, bloom $glow"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "a stage drawing into its texture stores what it wrote: a translucent pixel through BLOOM keeps its brightness" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/tr"
    # 25% opaque red over the black window: 64 red. Without native transparency blending was on for the stages too,
    # so the bloom stage read the color times its alpha and the alpha squared, and drew 4
    printf 'out vec4 fragment;\nvoid main() { fragment = vec4(1.0, 0.0, 0.0, 0.25); }\n' > "$USERDIR/tr/1.frag"
    printf '#include ":util/premultiply.frag"\n' > "$USERDIR/tr/2.frag"
    printf '#define BLOOM 1\n#include ":util/bloom.frag"\n' > "$USERDIR/tr/3.frag"
    local op red
    for op in none xroot native; do
        SHOT_MODULE=tr SHOT_GEOMETRY="100 100" SHOT_PIXEL="50 50" run gain_shot 0.5 -r "setopacity $op"
        red=${lines[-1]%%,*}
        (( red >= 60 && red <= 70 )) || { echo "setopacity $op: ${lines[-1]}, want about 64,0,0"; return 1; }
    done
}

@test "setbufscale with setaccelfft false: frames without new audio draw the spectrum, not the wave" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    local scale sum=()
    # uncapped, so most frames come between audio updates; the CPU FFT runs only on those with new audio, and the
    # scaled buffers were rebuilt from the raw samples on the others: the wave, lighting every bar (2.3 to 2.9
    # times as bright as with setbufscale 1, which keeps the transformed buffer)
    for scale in 1 2; do
        SHOT_MODULE=bars SHOT_PIXEL=sum SHOT_GEOMETRY="200 100" SHOT_SCREEN=320x240x24 run gain_shot 0.5 \
            -r 'setaccelfft false' -r "setbufscale $scale" -r 'setframerate 0' -r 'setswap 0'
        [ "$status" -eq 0 ] || { echo "$output"; return 1; }
        sum+=("$output")
    done
    (( sum[0] > 100000 && sum[1] < sum[0] * 3 / 2 )) \
        || { echo "brightness with setbufscale 1: ${sum[0]}, with 2: ${sum[1]}"; return 1; }
}

@test "setsmoothpass false: the GPU FFT passes hand the stage back its program and framebuffer, so it draws" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    local smooth raw
    SHOT_MODULE=bars SHOT_PIXEL=sum run gain_shot 0.5
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    smooth=$output
    SHOT_MODULE=bars SHOT_PIXEL=sum run gain_shot 0.5 -r 'setsmoothpass false'
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    raw=$output
    # the bars without the smoothing pass are taller and narrower, but there; before the fix the window was black
    (( smooth > 20000 && raw > smooth / 10 )) || { echo "brightness with the smoothing pass: $smooth, without: $raw"; return 1; }
}

@test "halo: particles rise off the ring with sound, none in silence; the ring stays" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    local quiet loud tone
    # lit pixels beyond the ring (radius 128, up to 138 with the bass) and on it; no smoke or glow, the particles alone
    count() {
        python3 -I - "$SANDBOX/shot.png" <<'PY'
import math, sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
beyond = ring = 0
for y in range(400):
    for x in range(400):
        if max(img.getpixel((x, y))) > 40:
            d = math.hypot(x - 200, y - 200)
            if d > 150: beyond += 1
            elif 125 < d < 141: ring += 1
print(beyond, ring)
PY
    }
    for tone in 0 25; do
        SHOT_MODULE=halo SHOT_GEOMETRY="400 400" SHOT_SCREEN=640x480x24 SHOT_PIXEL="0 0" SHOT_TONE=$tone \
            run gain_shot 0.5 -D SMOKE=0 -D BLOOM=0 -D FIT=0 -r 'setidle 0'
        [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
        if (( tone )); then loud=$(count); else quiet=$(count); fi
    done
    local qb=${quiet% *} qr=${quiet#* } lb=${loud% *} lr=${loud#* }
    (( qb < 5 && qr > 300 && lb > 30 && lr > 300 )) || { echo "silence: $quiet, tone: $loud (beyond the ring, on it)"; return 1; }
}

@test "radial, circle and halo: which side of the low end each channel draws on (one channel at a time)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    # the tone in the left channel alone: the lower left or the lower right quarter (beyond the ring, toward the
    # low end at the bottom) holds most of what it lights. Pins each module's orientation
    side() {
        python3 -I - "$SANDBOX/shot.png" <<'PY'
import math, sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
left = right = 0
for y in range(200, 400):
    for x in range(400):
        if max(img.getpixel((x, y))) > 40 and math.hypot(x - 200, y - 200) > 140:
            if x < 200: left += 1
            else: right += 1
print("left" if left > 2 * right else "right" if right > 2 * left else "both:%d:%d" % (left, right))
PY
    }
    local m want got opts
    for m in radial:left circle:right halo:right; do
        want=${m#*:}; m=${m%%:*}
        opts=()
        [ "$m" = halo ] && opts=(-D SMOKE=0 -D BLOOM=0 -D FIT=0)
        SHOT_MODULE=$m SHOT_GEOMETRY="400 400" SHOT_SCREEN=640x480x24 SHOT_PIXEL="0 0" SHOT_RIGHT=0 \
            run gain_shot 0.5 "${opts[@]}"
        [ "$status" -eq 0 ] || { echo "$m: $output"; return 1; }
        got=$(side)
        [ "$got" = "$want" ] || { echo "$m, left channel: $got, not $want"; return 1; }
    done
}

@test "halo: FIT shrinks it into a window too small for it; FIT 0 runs off the edges" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    # 250 px: the ring alone (radius 128) is wider. Lit pixels on the window's border, and in all
    count() {
        python3 -I - "$SANDBOX/shot.png" <<'PY'
import sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
edge = lit = 0
for y in range(250):
    for x in range(250):
        if max(img.getpixel((x, y))) > 40:
            lit += 1
            if x < 2 or y < 2 or x > 247 or y > 247: edge += 1
print(edge, lit)
PY
    }
    local fit got
    for fit in 1 0; do
        SHOT_MODULE=halo SHOT_GEOMETRY="250 250" SHOT_SCREEN=640x480x24 SHOT_PIXEL="0 0" \
            run gain_shot 0.5 -D SMOKE=0 -D BLOOM=0 -D FIT=$fit
        [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
        got=$(count)
        if (( fit )); then
            (( ${got% *} == 0 && ${got#* } > 100 )) || { echo "FIT 1: on the edge, lit: $got"; return 1; }
        else
            (( ${got% *} > 0 )) || { echo "FIT 0: on the edge, lit: $got"; return 1; }
        fi
    done
}

@test "halo: RISE INWARD sends the particles toward the center, none past the ring" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    SHOT_MODULE=halo SHOT_GEOMETRY="400 400" SHOT_SCREEN=640x480x24 SHOT_PIXEL="0 0" \
        run gain_shot 0.5 -D SMOKE=0 -D BLOOM=0 -D FIT=0 -D RISE=INWARD
    [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
    # lit pixels well inside the ring (radius 128) and well beyond it (its bass pulse reaches 138)
    run python3 -I - "$SANDBOX/shot.png" <<'PY'
import math, sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
inside = beyond = 0
for y in range(400):
    for x in range(400):
        if max(img.getpixel((x, y))) > 40:
            d = math.hypot(x - 200, y - 200)
            if d < 115: inside += 1
            elif d > 150: beyond += 1
print(inside, beyond)
PY
    local inside=${output% *} beyond=${output#* }
    (( inside > 30 && beyond < 5 )) || { echo "lit inside the ring: $inside, beyond it: $beyond"; return 1; }
}

@test "halo: particles light on both sides of the bottom alike, the left channel on one, the right on the other" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    SHOT_MODULE=halo SHOT_GEOMETRY="400 400" SHOT_SCREEN=640x480x24 SHOT_PIXEL="0 0" \
        run gain_shot 0.5 -D SMOKE=0 -D BLOOM=0 -D FIT=0
    [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/glava.log"; return 1; }
    # lit pixels beyond the ring in each quarter. The low end is at the bottom, the left channel to one side and the
    # right to the other, and the tone is the same in both, so the lower quarters match; a particle's angle runs on
    # past PI, and the lower right once read past the end of the spectrum (15 lit to the lower left's 1600)
    run python3 -I - "$SANDBOX/shot.png" <<'PY'
import math, sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
q = [0, 0, 0, 0]  # upper-left, upper-right, lower-left, lower-right
for y in range(400):
    for x in range(400):
        if max(img.getpixel((x, y))) > 40 and math.hypot(x - 200, y - 200) > 150:
            q[(2 if y >= 200 else 0) + (1 if x >= 200 else 0)] += 1
print(*q)
PY
    local ul ur ll lr
    read -r ul ur ll lr <<< "$output"
    (( ll > 100 && lr > 100 && ll * 3 > lr && lr * 3 > ll )) \
        || { echo "lit beyond the ring: upper left $ul, upper right $ur, lower left $ll, lower right $lr"; return 1; }
}

@test "the vu module: LEDS light up to the level, NEEDLE moves its needle with it" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    # -6.02 dBFS with VU_REFERENCE -6.02 reads 0 VU: of 24 segments from -30 to +3, segment 21 (from -1.1 VU) is the
    # last lit. The left meter is 194 wide, 8.08 a segment: segment 21's center is at x 173, segment 23's at x 189
    local lit off
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_PIXEL="173 20" run gain_shot 0.5 -D STYLE=LEDS -D LAYOUT=SIDE -D VU_REFERENCE=-6.02 -D 'PALETTE=#00ff00'
    lit=${lines[0]}
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_PIXEL="189 20" run gain_shot 0.5 -D STYLE=LEDS -D LAYOUT=SIDE -D VU_REFERENCE=-6.02 -D 'PALETTE=#00ff00'
    off=${lines[0]}
    near 0,255,0 "$lit" && (( ${off#*,} < 80 )) || { echo "lit $lit, off $off"; cat "$SANDBOX/glava.log"; return 1; }
    # NEEDLE: at 0 VU the needle points at scale_pos(0) = 0.708 of the way across its 100 degrees, right of center;
    # silence leaves it at the left end. Compare the needle's column a little above its pivot: 300x150 meters
    SHOT_MODULE=vu SHOT_GEOMETRY="612 150" SHOT_SCREEN=640x480x24 SHOT_PIXEL="0 0" run gain_shot 0.5 -D VU_REFERENCE=-6.02 -D 'NEEDLE_COLOR=#ff0000' \
        -D 'FACE=vec4(0.0)' -D 'SCALE_COLOR=vec4(0.0)' -D 'RED_ZONE=vec4(0.0)' -D 'PEAK_COLOR=vec4(0.0)'
    python3 -I - "$SANDBOX/shot.png" <<'PY' || { cat "$SANDBOX/glava.log"; return 1; }
import math, sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
# the needle crosses the row 60 px above the face's bottom (y 89 in the image) at x = 150 + (60 + 22.5) tan(angle)
angle = (0.708 * 2 - 1) * math.radians(50)
want = 150 + (60 + 22.5) * math.tan(angle)
row = [x for x in range(300) if img.getpixel((x, 89))[0] > 128]
assert row and abs(sum(row) / len(row) - want) < 4, (row, want)
PY
}

@test "vu: LAYOUT AUTO stacks LED ladders in a wide window, each the window's length (dials stay side by side)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    # 400x40: two 400x14 ladders with the 12 px gap between, left on top (image rows 0-13). At 0 VU (-6.02 dBFS) the
    # last lit of 24 segments is 21, its center at x 358; segment 23 (x 391) is off, and the gap (row 20) is empty
    local lit off gap
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_SCREEN=640x480x24 SHOT_PIXEL="358 7" run gain_shot 0.5 -D STYLE=LEDS -D VU_REFERENCE=-6.02 -D 'PALETTE=#00ff00'
    lit=${lines[0]}
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_SCREEN=640x480x24 SHOT_PIXEL="391 7" run gain_shot 0.5 -D STYLE=LEDS -D VU_REFERENCE=-6.02 -D 'PALETTE=#00ff00'
    off=${lines[0]}
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_SCREEN=640x480x24 SHOT_PIXEL="358 20" run gain_shot 0.5 -D STYLE=LEDS -D VU_REFERENCE=-6.02 -D 'PALETTE=#00ff00'
    gap=${lines[0]}
    near 0,255,0 "$lit" && (( ${off#*,} < 80 )) && near 0,0,0 "$gap" \
        || { echo "lit $lit, off $off, gap $gap"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "an audio texture no stage reads is not uploaded (wave's other channel), and the channel read still draws" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    local c want
    for c in LEFT RIGHT MIX; do
        case $c in LEFT) want="'audio_r'" ;; RIGHT) want="'audio_l'" ;; MIX) want= ;; esac
        run xvfb_run 320x240x24 "$GLAVA" "${AUDIO[@]}" -m wave -D CHANNEL=$c --check -v
        [ "$status" -eq 0 ] || { echo "$c: $output"; return 1; }
        local dropped
        dropped=$(grep -o "'audio_[lr]' is not read" <<< "$output" | cut -d' ' -f1 | tr '\n' ' ')
        [ "${dropped% }" = "$want" ] || { echo "$c: dropped '$dropped', want '$want'"; return 1; }
        # the tone fills the window's height with the wave; without the dropped bind's transform state the one
        # kept would read the wrong slot
        SHOT_MODULE=wave SHOT_GEOMETRY="200 100" SHOT_PIXEL=bbox run gain_shot 0.5 -D CHANNEL=$c
        [[ ${lines[-1]} =~ ^[0-9]+\ ([0-9]+)\ [0-9]+\ ([0-9]+)$ ]] && (( BASH_REMATCH[2] - BASH_REMATCH[1] > 80 )) \
            || { echo "$c: bbox ${lines[-1]}"; cat "$SANDBOX/glava.log"; return 1; }
    done
}

@test "setidle: the vu meters come to rest before glava stops drawing (the frame left on screen is the silent one)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    local vu=(-D STYLE=LEDS -D VU_REFERENCE=-6.02 -D 'PALETTE=#00ff00') rest tone settled fps
    # the image's total brightness: silent from the start (drawing on: idle from the start can stop before the
    # frames the shot waits for), under the tone, and 14 s after a 1 s tone: the peak holds 1.5 s, then falls 20 dB
    # a second to the -120 dB floor, and only then does glava stop drawing
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_PIXEL=sum SHOT_TONE=0 SHOT_WAIT=2 run gain_shot 0.5 -r 'setidle 0' "${vu[@]}"
    rest=$(grep -xE '[0-9]+' <<< "$output" | tail -1)
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_PIXEL=sum SHOT_WAIT=1 run gain_shot 0.5 -r 'setidle 1' "${vu[@]}"
    tone=$(grep -xE '[0-9]+' <<< "$output" | tail -1)
    SHOT_MODULE=vu SHOT_GEOMETRY="400 40" SHOT_PIXEL=sum SHOT_TONE=1 SHOT_WAIT=14 run gain_shot 0.5 -r 'setidle 1' "${vu[@]}"
    settled=$(grep -xE '[0-9]+' <<< "$output" | tail -1)
    # one FPS line a second while it draws: idle, they stop before the shot
    fps=$(grep -c '^FPS:' "$SANDBOX/glava.log")
    (( tone > rest * 2 )) || { echo "the tone lit nothing: rest $rest, tone $tone"; return 1; }
    (( fps <= 10 )) || { echo "never went idle: $fps FPS lines"; cat "$SANDBOX/glava.log"; return 1; }
    (( settled == rest )) || { echo "left on screen: $settled, at rest $rest (tone $tone)"; return 1; }
}

@test "presets/two-pass-glow: the glow surrounds what the first pass drew and stays off the far edges (no wrapping)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    "$GLAVA" --copy-config >/dev/null
    cp -r "$SRCDIR/presets/two-pass-glow/glow" "$USERDIR/"
    # the preset's 2.frag over a fixed first pass, not the audio (a loaded machine stutters the tone, and bars can
    # reach any edge): a 40 px white square in the bottom-left corner. Taps that wrapped would light the top rows
    # and the right edge
    cat > "$USERDIR/glow/1.frag" <<'GLSL'
out vec4 fragment;
void main() {
    fragment = all(lessThan(gl_FragCoord.xy, vec2(40.0))) ? vec4(1.0) : vec4(0.0);
}
GLSL
    SHOT_MODULE=glow SHOT_GEOMETRY="200 100" SHOT_PIXEL=bbox run gain_shot 0.5
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    run python3 -I - "$SANDBOX/shot.png" <<'PY'
import sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
h = 100  # the window's height: the shot is larger, with the window at its top left
top = [img.getpixel((x, y)) for x in range(200) for y in range(4)]
right = [img.getpixel((199, y)) for y in range(100)]
assert max(map(max, top)) < 4, ("top rows lit", max(top))
assert max(map(max, right)) < 4, ("right edge lit", max(right))
assert min(img.getpixel((20, h - 20))) > 250, ("the square", img.getpixel((20, h - 20)))
glow = img.getpixel((44, h - 20))
assert 8 < min(glow) and max(glow) < 250, ("no glow beside the square", glow)
PY
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "circle: INNER (@bg) fills the ring, and SPECTRUM colors the line by angle" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    SHOT_MODULE=circle SHOT_GEOMETRY="200 200" SHOT_PIXEL="100 100" run gain_shot 0.5 -D C_RADIUS=40 -D 'INNER=#00ff00'
    near 0,255,0 "${lines[-1]}" || { echo "INNER: $output"; return 1; }
    SHOT_MODULE=circle SHOT_GEOMETRY="200 200" SHOT_PIXEL="100 100" run gain_shot 0.5 -D C_RADIUS=40
    near 0,0,0 "${lines[-1]}" || { echo "INNER by default: $output"; return 1; }
    # the line starts at the bottom (ROTATE PI/2): the low end of the spectrum is the first color, the top the last
    SHOT_MODULE=circle SHOT_GEOMETRY="200 200" SHOT_PIXEL=bbox run gain_shot 0.5 -D C_RADIUS=40 -D C_LINE=4 \
        -D COLOR_MODE=SPECTRUM -D 'PALETTE=#ff0000, #0000ff'
    run python3 -I - "$SANDBOX/shot.png" <<'PY'
import sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
column = lambda ys: [img.getpixel((100, y)) for y in ys if max(img.getpixel((100, y))) > 60]
top, bottom = column(range(40, 75)), column(range(125, 200))
# by hue, not brightness: the line's anti-aliased edge pixels are dimmer (as (1, 0, 99))
assert top and all(p[2] > 3 * p[0] for p in top) and max(p[2] for p in top) > 200, ("top", top)
assert bottom and all(p[0] > 3 * p[2] for p in bottom) and max(p[0] for p in bottom) > 200, ("bottom", bottom)
PY
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "setautogain raises a quiet input and lowers a loud one to its level; off, the input is as captured" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    run gain_shot 0.05
    [ "$status" = 0 ] && (( lines[0] < 25 )) || { echo "off, quiet: $output"; return 1; }
    run gain_shot 0.05 -r 'setautogain 0.7'
    [ "$status" = 0 ] && (( lines[0] > 160 && lines[0] < 200 )) || { echo "quiet: $output"; cat "$SANDBOX/glava.log"; return 1; }
    run gain_shot 0.95 -r 'setautogain 0.3'
    [ "$status" = 0 ] && (( lines[0] > 60 && lines[0] < 95 )) || { echo "loud: $output"; return 1; }
}

# image_module: a two-stage module `img` using both kinds of image: an r32ui counter at layout binding 3 that stage 1
# adds 1 to each frame, and `#request image acc r32f` that stage 1 stores 0.5 in; stage 2 shows red once the counter
# reached 10 (kept between frames, shared by the stages) and the stored value as green
image_module() {
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/img"
    cat > "$USERDIR/img/1.frag" <<'GLSL'
layout(binding = 3, r32ui) uniform uimage2D counter;
#request image acc r32f
layout(r32f) uniform image2D acc;
out vec4 fragment;
void main() {
    ivec2 p = ivec2(gl_FragCoord.xy);
    imageAtomicAdd(counter, p, 1u);
    imageStore(acc, p, vec4(0.5));
    fragment = vec4(0.0);
}
GLSL
    cat > "$USERDIR/img/2.frag" <<'GLSL'
layout(binding = 3, r32ui) uniform uimage2D counter; // the same image as stage 1's
#request image acc r32f
layout(r32f) uniform image2D acc;
out vec4 fragment;
void main() {
    ivec2 p = ivec2(gl_FragCoord.xy);
    fragment = vec4(imageLoad(counter, p).r >= 10u ? 1.0 : 0.0, imageLoad(acc, p).r, 0.0, 1.0);
}
GLSL
}

@test "image textures: a layout(binding) image and a #request image, kept between frames and shared by the stages" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    image_module
    cat > "$SANDBOX/img.sh" <<SH
GLAVA_WM_WAIT=0 timeout 30 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 100' -r 'setidle 0' \\
    -r 'setprintframes true' -r 'setversion 4 5' -r 'setshaderversion 450' -m img > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
wait_frames "$SANDBOX/glava.log" 2 \$glava && shoot "$SANDBOX/shot.png"
kill \$glava 2>/dev/null
wait
SH
    xvfb_run 320x240x24 bash "$SANDBOX/img.sh" > /dev/null 2>&1
    [ -f "$SANDBOX/shot.png" ] || { cat "$SANDBOX/glava.log"; return 1; }
    run python3 -I - "$SANDBOX/shot.png" <<'PY'
import sys
from PIL import Image
print("%d,%d,%d" % Image.open(sys.argv[1]).convert("RGB").getpixel((100, 50)))
PY
    near 255,128,0 "$output" || { echo "pixel $output"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "image textures: below GLSL 4.20 a hint names the requests, and a bad format or unit is a config error" {
    image_module
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -m img -r 'setversion 3 3' -r 'setshaderversion 330'
    [ "$status" -ne 0 ] && [[ $output == *"image load/store needs GLSL 4.20 and OpenGL 4.2"* ]] \
        || { echo "$status: $output"; return 1; }
    sed -i 's/#request image acc r32f/#request image acc r33q/' "$USERDIR/img/1.frag"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -m img -r 'setversion 4 5' -r 'setshaderversion 450'
    [ "$status" -eq 2 ] && [[ $output == *"#request image acc: unknown format 'r33q'"* ]] \
        || { echo "$status: $output"; return 1; }
    image_module
    sed -i 's/binding = 3, r32ui) uniform uimage2D counter; \/\/ the same/binding = 3, r32i) uniform iimage2D counter; \/\/ not the same/' \
        "$USERDIR/img/2.frag"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -m img -r 'setversion 4 5' -r 'setshaderversion 450'
    [ "$status" -eq 2 ] && [[ $output == *"image unit 3 declared as r32i, and elsewhere as r32ui"* ]] \
        || { echo "$status: $output"; return 1; }
}

@test "every module compiles with BEAT_FLASH, BASS_PULSE and a one-color palette in each COLOR_MODE" {
    # A compiler that folds the palette's length (NVIDIA's) rejects an index it can prove out of bounds, which
    # llvmpipe lets through: GLAVA_TEST_RENDER=1 runs this on the GPU
    cat > "$SANDBOX/cases.sh" <<'SH'
check() {
    out=$(timeout 60 "$GLAVA" -a fifo -r "setsource $SANDBOX/audio.fifo" --check "$@" 2>&1) \
        || echo "FAILED $*: $out"
}
for m in $("$GLAVA" --list=modules | cut -f1 | grep -vx test); do
    check -m "$m" -D BEAT_FLASH=0.5
    check -m "$m" -D BLOOM=50 -D BLOOM_REACT=0
    for mode in HEIGHT SPECTRUM LEVEL CYCLE HUE DRIFT FLOW PULSE; do check -m "$m" -D 'PALETTE=#ff0000' -D COLOR_MODE=$mode; done
    check -m "$m" -D "PALETTE=#ff0000" -D COLOR_MODE=DRIFT -D DRIFT_STOPS=1
    check -m "$m" -D "PALETTE=#ff0000, #00ff00" -D COLOR_MODE=DRIFT -D DRIFT_STOPS=1
    # more stops than the shuffle holds (8): the first 8 drift
    check -m "$m" -D "PALETTE=#100000, #200000, #300000, #400000, #500000, #600000, #700000, #800000, #900000, #a00000" \
        -D COLOR_MODE=DRIFT -D DRIFT_STOPS=1
done
check -m radial -D 'BASS_PULSE=PX(20)'
check -m circle -D 'BASS_PULSE=PX(20)' -D CENTER_OFFSET_X=40 -D CENTER_OFFSET_Y=-20
for m in bars graph wave; do check -m "$m" -D MIRROR_YX=1; done
check -m graph -D MIRROR_YX=1 -D INVERT=1
echo done
SH
    run on_display env GLAVA="$GLAVA" SANDBOX="$SANDBOX" bash "$SANDBOX/cases.sh"
    [[ $output == *done* && $output != *FAILED* ]] || { echo "$output"; return 1; }
}

# module_shot MODULE GEOMETRY ARGS...: MODULE in a window of GEOMETRY ("400 200") with an 80 Hz tone, to $SANDBOX/shot.png
module_shot() {
    local m=$1 geometry=$2
    shift 2
    SHOT_MODULE=$m SHOT_GEOMETRY=$geometry SHOT_SCREEN=640x480x24 SHOT_FREQ=80 SHOT_PIXEL="0 0" SHOT_WAIT=1 \
        run gain_shot 0.5 "$@"
    [ "$status" -eq 0 ] || { echo "$m: $output"; return 1; }
}

# shot_check ARGS... < SCRIPT: a python script with the shot as `img` (RGB) and `lit`, a pixel's brightest channel
shot_check() {
    python3 -I -c 'import math, sys
from PIL import Image
img = Image.open(sys.argv[1]).convert("RGB")
lit = lambda x, y: max(img.getpixel((x, y)))
exec(sys.stdin.read())' "$SANDBOX/shot.png" "$@" || { cat "$SANDBOX/glava.log"; return 1; }
}

@test "radial: every bar is whole and has one value, whatever ROTATE and NBARS" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    local n
    for n in 40 41; do
        # every other bar red, the rest blue, all longer than the window
        module_shot radial "400 400" -D NBARS=$n -D ROTATE=1.0 -D BAR_WIDTH=12 -D C_RADIUS=60 -D AMPLIFY=1000000.0 \
            -D 'COLOR=(mod(floor(pos * 20.0 + 0.5), 2.0) < 0.5 ? #ff0000 : #0000ff)'
        shot_check $n <<'PY'
# round the circle at 170 px: the runs of one color
ring = []
for i in range(7200):
    a = i * math.pi / 3600
    r, g, b = img.getpixel((int(200 + 170 * math.cos(a)), int(200 + 170 * math.sin(a))))
    ring.append("r" if r > 128 else "b" if b > 128 else ".")
start = ring.index(".")
ring = ring[start:] + ring[:start]
runs = [run for run in "".join(ring).split(".") if run]
assert len(runs) == 40, (sys.argv[2], len(runs))
assert all(len(set(run)) == 1 for run in runs), "a bar with two values"
assert min(map(len, runs)) > 0.6 * max(map(len, runs)), sorted(map(len, runs))
PY
    done
}

@test "bars: setreference keeps the gaps, and a window narrower than two bars still draws" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    module_shot bars "402 200" -r 'setreference 400' -D BAR_OUTLINE_WIDTH=0 -D AMPLIFY=1000000.0 -D PALETTE=#ffffff
    shot_check <<'PY'
row = "".join("#" if lit(x, 190) > 100 else "." for x in range(402))
bars = [b for b in row.split(".") if b]
assert len(bars) > 80 and max(map(len, bars)) <= 4, row
PY
    module_shot bars "201 200" -D BAR_WIDTH=100 -D BAR_OUTLINE_WIDTH=0 -D AMPLIFY=1000000.0 -D PALETTE=#ffffff
    shot_check <<'PY'
assert sum(lit(x, 190) > 100 for x in range(201)) > 150
PY
}

@test "circle: C_SMOOTH's soft edge is as bright as its coverage" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    module_shot circle "300 300" -r 'setopacity native' -r 'setbg 00000000' -D BLOOM=0 -D PALETTE=#ffffff -D OUTLINE=#ffffff \
        -D C_RADIUS=80 -D C_LINE=6 -D AMPLIFY=0
    shot_check <<'PY'
edge = [lit(x, y) for x in range(300) for y in range(300) if 0 < lit(x, y) < 250]
assert len(edge) > 200, len(edge)
# eighths of white: the share of the eight neighbours on the line
odd = [v for v in edge if min(abs(v - 255 * n / 8) for n in range(1, 8)) > 2]
assert not odd, sorted(set(odd))
PY
}

@test "smooth_audio at 1.0 is the last texel, not the empty one past it (graph's JOIN_CHANNELS with DIRECTION -1)" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/lastbin"
    cat > "$USERDIR/lastbin/1.frag" <<'GLSL'
#include ":util/smooth.glsl"
#request uniform "audio_sz" audio_sz
uniform int audio_sz;
#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;
out vec4 fragColor;
void main() {
    float last = texelFetch(audio_l, audio_sz - 1, 0).r, got = smooth_audio(audio_l, audio_sz, 1.0);
    fragColor = last <= 0.0 ? vec4(0, 0, 1, 1) : abs(got - last) < 1e-6 ? vec4(0, 1, 0, 1) : vec4(1, 0, 0, 1);
}
GLSL
    # a tone near the top of the spectrum, so its last texel has a value
    SHOT_MODULE=lastbin SHOT_FREQ=19000 SHOT_WAIT=1 SHOT_PIXEL="50 50" run gain_shot 0.9
    [ "$output" = 0,255,0 ] || { echo "$output (blue: no value to test with)"; cat "$SANDBOX/glava.log"; return 1; }
}

@test "vu: a dial too narrow for its height stays whole, in the middle" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    module_shot vu "120 400" -r 'setmirror true' -D 'FACE=vec4(0.0)' -D SCALE_COLOR=#00ff00 -D RED_ZONE=#00ff00 \
        -D NEEDLE_COLOR=#00ff00 -D 'PEAK_COLOR=vec4(0.0)'
    shot_check <<'PY'
rows = [y for y in range(400) if any(lit(x, y) > 100 for x in range(120))]
assert rows and rows[0] > 100 and rows[-1] < 300 and rows[-1] - rows[0] > 50, (rows[:1], rows[-1:])
PY
}

@test "CENTER MINIBARS has each channel on the ring's side, and follows INVERT" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    local m want i
    for m in halo:0:right halo:1:left circle:0:right radial:0:left radial:1:right; do
        IFS=: read -r m i want <<< "$m"
        # the left channel alone
        SHOT_RIGHT=0 module_shot $m "300 300" -D CENTER=MINIBARS -D INVERT=$i -D PALETTE=#ffffff -D C_RADIUS=128 -D BLOOM=0 \
            -D CENTER_AMPLIFY=3 $([ $m = halo ] && echo "-D SMOKE=0 -D FIT=0")
        shot_check $want <<'PY' || { echo "$m INVERT $i: not $want"; return 1; }
inside = [x for x in range(300) for y in range(300) if lit(x, y) > 60 and math.hypot(x - 150, y - 150) < 110]
left = sum(x < 150 for x in inside); right = len(inside) - left
print(left, right)
assert (left > 1.5 * right) if sys.argv[2] == "left" else (right > 1.5 * left)
PY
    done
}

@test "module settings: BRIGHTEN 0 keeps the wave's color, PALETTE_PERIOD 0 stands still, halo's line stays visible when shrunk" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    module_shot wave "300 300" -D BRIGHTEN=0 -D PALETTE=#ff0000 -D AMPLIFY=250 -D BLOOM=0
    shot_check <<'PY'
seen = {img.getpixel((x, y)) for x in range(300) for y in range(300) if lit(x, y) > 200}
assert seen == {(255, 0, 0)}, list(seen)[:5]
PY
    local mode
    for mode in CYCLE DRIFT; do
        module_shot wave "300 300" -D COLOR_MODE=$mode -D PALETTE_PERIOD=0 -D BRIGHTEN=0 -D PALETTE=#00ff00,#0000ff -D BLOOM=0
        shot_check <<'PY' || { echo "$mode: nothing drawn"; return 1; }
assert sum(lit(x, y) > 200 for x in range(300) for y in range(300)) > 200
PY
    done
    module_shot halo "60 60" -D PARTICLES=0 -D SMOKE=0 -D BLOOM=0 -D PALETTE=#ffffff -D RING=#ffffff
    shot_check <<'PY'
rays = []
for i in range(36):
    a = i * math.pi / 18
    rays.append(max(lit(int(30 + r * math.cos(a) / 2), int(30 + r * math.sin(a) / 2)) for r in range(8, 58)))
assert min(rays) > 120, rays
PY
}

@test "radial: PARTICLE_LIFT 1 starts the particles at the bars' tips, with BASS_SWELL too" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    # bars wide enough to leave no gap and hide what is under them, near the ring; particles that hardly rise
    module_shot radial "400 400" -D NBARS=16 -D BAR_WIDTH=90 -D C_RADIUS=60 -D AMPLIFY=80 -D BASS_SWELL=1 -D PARTICLES=8 \
        -D PARTICLE_LIFT=1 -D SPREAD=1 -D PARTICLE_SIZE=6 -D PARTICLE_COLOR=#ff0000 -D PARTICLE_GAIN=100 -D PALETTE=#0000ff -D OUTLINE=#0000ff -D BLOOM=0
    shot_check <<'PY'
red  = [math.hypot(x - 200, y - 200) for x in range(400) for y in range(400) if img.getpixel((x, y))[0] > 100]
blue = [math.hypot(x - 200, y - 200) for x in range(400) for y in range(400) if img.getpixel((x, y))[2] > 100]
print("red", len(red), "furthest", max(red, default=0), "bars to", max(blue))
assert max(red, default=0) > max(blue) - 6
PY
}

@test "rc.glsl includes @file and :file; a module named with -m may have a space; inf is refused; no module is an event" {
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/my mod"
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(1.0); }\n' > "$USERDIR/my mod/1.frag"
    printf '#include "@smooth_parameters.glsl"\n#include ":mine.glsl"\n' > "$USERDIR/inc.glsl"
    printf '#request mod "my mod"\n' > "$USERDIR/mine.glsl"
    render -e inc.glsl
    assert_rendered
    render -m "my mod"
    assert_rendered
    render -r 'setsmoothfactor inf'
    [ "$status" -eq 2 ] || { echo "$status: $output"; return 1; }
    [[ $output == *"expects a number, got 'inf'"* ]] || { echo "$output"; return 1; }
    printf '#request setgeometry 0 0 100 100\n' > "$USERDIR/none.glsl"
    render -e none.glsl --status-fd=1
    [ "$status" -eq 2 ] || { echo "$status: $output"; return 1; }
    [[ $output == *'"event":"error","kind":"config"'*"No module was selected in none.glsl"* ]] || { echo "$output"; return 1; }
}

@test "--pipe: a value for the default binding may end in spaces" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    "$GLAVA" --copy-config >/dev/null
    mkdir -p "$USERDIR/plain"
    printf '#if USE_STDIN == 1\n#define IN STDIN\n#endif\nout vec4 fragColor;\nvoid main() { fragColor = IN; }\n' > "$USERDIR/plain/1.frag"
    cat > "$SANDBOX/run.sh" <<SH
. "$SRCDIR/tests/shoot.bash"
{ printf '#00ff00  \n'; sleep 8; } | GLAVA_WM_WAIT=0 timeout 10 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -m plain --stdin=vec4 \
    -r 'setgeometry 0 0 100 100' -r 'setidle 0' -r 'setprintframes true' > "$SANDBOX/glava.log" 2>&1 &
wait_frames "$SANDBOX/glava.log" 2 \$! && shoot "$SANDBOX/shot.png"
kill \$! 2>/dev/null; wait
SH
    xvfb "" bash "$SANDBOX/run.sh" >/dev/null 2>&1
    shot_check <<'PY'
assert img.getpixel((50, 50)) == (0, 255, 0), img.getpixel((50, 50))
PY
}

@test "small windows: circle's and radial's ring stays whole when setreference makes its line thinner than a pixel" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    local m
    for m in circle radial; do
        # C_LINE is 1.5 or 2 pixels of 1080, in a window 200 high; the ring's radius is 64 pixels
        module_shot "$m" "400 200" -r 'setreference 1080' -D OUTLINE=#ffffff -D AMPLIFY=0 -D BLOOM=0 -D 'C_RADIUS=PX(345.6)'
        shot_check "$m" <<'PY'
at = lambda r, a: lit(int(200 + r * math.cos(a)), int(100 + r * math.sin(a)))
dark = sum(max(at(r, a * math.pi / 90) for r in range(54, 75)) < 60 for a in range(180))
assert dark < 20, f"{sys.argv[2]}: no line in {dark} of 180 directions"
PY
        module_shot "$m" "400 200" -D C_LINE=0 -D OUTLINE=#ffffff -D AMPLIFY=0 -D BLOOM=0 -D C_RADIUS=64
        shot_check "$m" <<'PY'
n = sum(lit(x, y) > 60 for x in range(400) for y in range(200))
assert n < 20, f"{sys.argv[2]}: C_LINE 0 drew {n} pixels"
PY
    done
}

# sizes_draw MODULE: it draws with every number setting a whole number (4, where the file has 4.5), with sizes scaled
# down to a fifth, and with a translucent palette at half the brightness
sizes_draw() {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    local m=$1 n whole=() max
    while read -r n; do whole+=(-D "$n"); done < <(python3 -I - "$SRCDIR/shaders/glava/$m.glsl" <<'PY'
import re, sys
for n, v in re.findall(r"(?m)^#define ([A-Z_]+) (?:PX\()?@[a-z_0-9]+:([0-9.]+)\)?", open(sys.argv[1]).read()):
    print(f"{n}={max(1, round(float(v))) if float(v) else 0}")
PY
)
    (( ${#whole[@]} >= 10 )) || { echo "$m: found only ${whole[*]}"; return 1; }
    drawn() {
        shot_check "$m $1" "$2" <<'PY'
n = sum(lit(x, y) > 40 for x in range(400) for y in range(200))
assert n > int(sys.argv[3]), f"{sys.argv[2]}: {n} pixels drawn"
PY
    }
    module_shot "$m" "400 200" "${whole[@]}"
    drawn "whole numbers" 500
    module_shot "$m" "400 200" -r 'setreference 1080'
    drawn "setreference 1080" 100
    [[ $m == @(bars|circle|graph|radial|wave) ]] || return 0 # halo's particles add up, vu has colors of its own
    for n in '#ffffff 255' '#ffffff80 128'; do
        module_shot "$m" "400 200" -D "PALETTE=${n% *}" -D BLOOM=0
        shot_check "$m" "${n#* }" <<'PY'
top = max(lit(x, y) for x in range(400) for y in range(200))
assert abs(top - int(sys.argv[3])) <= 2, f"{sys.argv[2]}: brightest {top}, not {sys.argv[3]}"
PY
    done
}

@test "bars: whole-number sizes, sizes scaled far down, translucent colors" { sizes_draw bars; }
@test "circle: whole-number sizes, sizes scaled far down, translucent colors" { sizes_draw circle; }
@test "graph: whole-number sizes, sizes scaled far down, translucent colors" { sizes_draw graph; }
@test "radial: whole-number sizes, sizes scaled far down, translucent colors" { sizes_draw radial; }
@test "wave: whole-number sizes, sizes scaled far down, translucent colors" { sizes_draw wave; }
@test "halo: whole-number sizes, sizes scaled far down" { sizes_draw halo; }
@test "vu: whole-number sizes, sizes scaled far down" { sizes_draw vu; }
@test "waterfall: whole-number sizes, sizes scaled far down" { sizes_draw waterfall; }

@test "halo: CENTER_OFFSET moves the ring down and left, by pixels of setreference's height" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    local o=(-D SMOKE=0 -D BLOOM=0 -D CENTER=NONE -D PARTICLES=0 -D RING=#ffffff -D BASS_PULSE=0) r
    for r in 0 400; do # 400: twice the window's height, so half the distance
        module_shot halo "400 200" -r "setreference $r" "${o[@]}" -D 'C_RADIUS=PX(40)'
        command cp "$SANDBOX/shot.png" "$SANDBOX/centered.png"
        module_shot halo "400 200" -r "setreference $r" "${o[@]}" -D 'C_RADIUS=PX(40)' -D 'CENTER_OFFSET_X=PX(60)' -D 'CENTER_OFFSET_Y=PX(20)'
        shot_check "$SANDBOX/centered.png" "$r" <<'PY'
def middle(p):
    b = Image.open(p).convert("L").crop((0, 0, 400, 200)).point(lambda v: 255 * (v > 60)).getbbox()
    return (b[0] + b[2]) / 2, (b[1] + b[3]) / 2
(x0, y0), (x1, y1) = middle(sys.argv[2]), middle(sys.argv[1])
k = 0.5 if sys.argv[3] == "400" else 1
assert abs(x0 - x1 - 60 * k) <= 2 and abs(y1 - y0 - 20 * k) <= 2, f"reference {sys.argv[3]}: {x0, y0} -> {x1, y1}"
PY
    done
}

@test "--watch reloads when a loaded file changes, however it is saved; a broken one leaves the shaders" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    [ "$(uname)" = Linux ] || skip "needs inotify"
    "$GLAVA" --copy-config >/dev/null
    mkdir "$SANDBOX/dots"
    mv "$USERDIR/rc.glsl" "$SANDBOX/dots/rc.glsl"
    ln -s "$SANDBOX/dots/rc.glsl" "$USERDIR/rc.glsl"
    rm "$USERDIR/smooth_parameters.glsl"
    local b=$USERDIR/bars.glsl n="grep -c '\"event\":\"reload' '$SANDBOX/status.jsonl' >> '$SANDBOX/counts'"
    COMMAND_IDLE="-r 'setidle 0' -m bars --watch" command_run \
        "SH:$n" "SH:echo x > '$USERDIR/unrelated.glsl'" "SH:$n" \
        "SH:sed 's/bar_width:5/bar_width:9/' '$b' > '$b.new'; mv '$b.new' '$b'" "SH:$n" \
        "SH:echo '#define BAR_GAP nonsense(' >> '$b'" "SH:$n" "SH:sed -i '\$d' '$b'" "SH:$n" \
        "SH:echo >> '$SANDBOX/dots/rc.glsl'" "SH:$n" \
        "SH:cp '$SRCDIR/shaders/glava/smooth_parameters.glsl' '$USERDIR/'" "SH:$n"
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    # none, unrelated file: none, renamed over, broken, mended, through a link, a user's copy of a default
    [ "$(tr '\n' ' ' < "$SANDBOX/counts")" = "0 0 1 2 3 4 5 " ] || { cat "$SANDBOX/counts" "$SANDBOX/status.jsonl" "$SANDBOX/glava.log"; return 1; }
    [ "$(grep -c '"event":"reload_failed"' "$SANDBOX/status.jsonl")" = 1 ] || { cat "$SANDBOX/status.jsonl"; return 1; }
}

@test "--watch goes on after the directory of a loaded file is replaced: moved over, deleted, a link led elsewhere" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    [ "$(uname)" = Linux ] || skip "needs inotify"
    "$GLAVA" --copy-config >/dev/null
    local u=$USERDIR n="sleep 1; grep -c '\"event\":\"reload\"' '$SANDBOX/status.jsonl' >> '$SANDBOX/counts'"
    mv "$u" "$u.a"
    cp -r "$u.a" "$u.b"
    ln -s "$u.a" "$u" # as a dotfiles manager or a versioned install has it
    COMMAND_IDLE="-r 'setidle 0' -m bars --watch" command_run \
        "SH:ln -sfn '$u.b' '$u'" "SH:$n" "SH:echo >> '$u.b/bars.glsl'" "SH:$n" \
        "SH:cp -r '$u.b' '$u.c'; mv '$u.b' '$u.old'; mv '$u.c' '$u.b'" "SH:$n" "SH:echo >> '$u.b/bars.glsl'" "SH:$n" \
        "SH:rm -r '$u.b'; sleep 1.5; cp -r '$u.old' '$u.b'" "SH:$n" "SH:echo >> '$u.b/bars.glsl'" "SH:$n" \
        "SH:echo >> '$u.old/bars.glsl'" "SH:$n"
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    # deleting it is a change of its own, and so is its return; the old one is no longer watched
    [ "$(tr '\n' ' ' < "$SANDBOX/counts")" = "1 2 3 4 6 7 7 " ] || { cat "$SANDBOX/counts" "$SANDBOX/status.jsonl" "$SANDBOX/glava.log"; return 1; }
}

@test "a reload that fails in rc.glsl closes the file" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    [ -d /proc/self/fd ] || skip "needs /proc"
    "$GLAVA" --copy-config >/dev/null
    local count="for f in /proc/\$pid/fd/*; do readlink \$f; done | grep -c rc.glsl >> '$SANDBOX/counts'"
    command_run "SH:printf '\n#request setswap nonsense\n' >> '$USERDIR/rc.glsl'" \
        '#reload' '#reload' '#reload' "SH:$count" "SH:sed -i '\$d' '$USERDIR/rc.glsl'" '#reload' "SH:$count"
    [ "$(grep -c '"event":"reload_failed"' "$SANDBOX/status.jsonl")" = 3 ] || { cat "$SANDBOX/status.jsonl" "$SANDBOX/glava.log"; return 1; }
    grep -q '"event":"reload"' "$SANDBOX/status.jsonl" || { cat "$SANDBOX/status.jsonl"; return 1; }
    [ "$(tr '\n' ' ' < "$SANDBOX/counts")" = "0 0 " ] || { echo "still open: $(< "$SANDBOX/counts")"; return 1; }
}

@test "a stage added or deleted while the module loads is left out, and nothing is written past the others" {
    command -v "${CC:-cc}" >/dev/null || skip "needs a C compiler for the shim"
    # the directory is read once for each stage and the gap after them, for the warning, and then to compile them:
    # on the sixth time a third stage is there, or the second is gone
    cat > "$SANDBOX/stages.c" <<'C'
#define _GNU_SOURCE
#include <dirent.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
DIR* opendir(const char* path) {
    static int times = 0;
    DIR* (*real)(const char*) = (DIR* (*)(const char*)) dlsym(RTLD_NEXT, "opendir");
    size_t len = strlen(path);
    if (len > 6 && !strcmp(path + len - 6, "/twost") && ++times == 6) {
        char f[4096];
        const char* rm = getenv("GLAVA_TEST_RM");
        snprintf(f, sizeof(f), "%s/%s", path, rm ? rm : "3.frag");
        if (rm) unlink(f);
        else {
            FILE* to = fopen(f, "w");
            fputs("out vec4 c; void main() { c = vec4(1); }\n", to);
            fclose(to);
        }
    }
    return real(path);
}
C
    "${CC:-cc}" -shared -fPIC -o "$SANDBOX/stages.so" "$SANDBOX/stages.c" -ldl
    local rm
    for rm in '' 2.frag; do
        rm -rf "$USERDIR/twost"
        mkdir -p "$USERDIR/twost"
        printf 'out vec4 c; void main() { c = vec4(1); }\n' | tee "$USERDIR/twost/1.frag" > "$USERDIR/twost/2.frag"
        run on_display env ${rm:+"GLAVA_TEST_RM=$rm"} ASAN_OPTIONS="${ASAN_OPTIONS:+$ASAN_OPTIONS:}verify_asan_link_order=0" \
            LD_PRELOAD="$SANDBOX/stages.so" timeout 60 "$GLAVA" "${AUDIO[@]}" -v --check -m twost
        [ "$status" -eq 0 ] || { echo "$rm: $status: $output"; return 1; }
        [[ $output == *"compiling: '1.frag'"* && $output != *"compiling: '3.frag'"* ]] || { echo "$output"; return 1; }
        if [ -n "$rm" ]; then [ ! -e "$USERDIR/twost/2.frag" ]; else [ -e "$USERDIR/twost/3.frag" ]; fi
    done
}

@test "setopacity xroot: a wallpaper changed while setidlehide hides the window is the one behind it when sound returns" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "needs its own Xvfb display, without a window manager"
    need_shots
    command -v "${CC:-cc}" >/dev/null || skip "needs a C compiler for the wallpaper"
    cat > "$SANDBOX/wall.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <X11/Xlib.h>
#include <X11/Xatom.h>
/* the wallpaper in argv[1]'s color, for as long as it runs */
int main(int argc, char** argv) {
    Display* d = XOpenDisplay(NULL);
    if (!d || argc < 2) return 1;
    Window root = DefaultRootWindow(d);
    Pixmap p = XCreatePixmap(d, root, 640, 480, DefaultDepth(d, 0));
    GC gc = XCreateGC(d, p, 0, NULL);
    XSetForeground(d, gc, strtoul(argv[1], NULL, 16));
    XFillRectangle(d, p, gc, 0, 0, 640, 480);
    XChangeProperty(d, root, XInternAtom(d, "_XROOTPMAP_ID", False), XA_PIXMAP, 32, PropModeReplace, (unsigned char*) &p, 1);
    XSync(d, False);
    puts("set"); fflush(stdout);
    sleep(60);
    return 0;
}
C
    "${CC:-cc}" -o "$SANDBOX/wall" "$SANDBOX/wall.c" -lX11
    cat > "$SANDBOX/tone.py" <<'PY'
import math, os, struct, sys, time
fd, end, t = os.open(sys.argv[1], os.O_WRONLY), time.time() + 8, 0
try:
    while time.time() < end:
        os.write(fd, b"".join(struct.pack("<hh", *[int(3000 * math.sin(i / 20))] * 2) for i in range(t, t + 441)))
        t += 441
        time.sleep(0.01)
except BrokenPipeError:
    pass
PY
    cat > "$SANDBOX/walls.sh" <<SH
. "$SRCDIR/tests/shoot.bash"
"$SANDBOX/wall" ff0000 > "$SANDBOX/set1" & one=\$!
wait_log "$SANDBOX/set1" set \$one
GLAVA_WM_WAIT=0 timeout 40 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -r 'setopacity xroot' -r 'setidle 1' -r 'setidlehide true' \
    -r 'setgeometry 0 0 200 200' -m wave --status-fd=7 7> "$SANDBOX/status.jsonl" > "$SANDBOX/glava.log" 2>&1 & glava=\$!
wait_log "$SANDBOX/status.jsonl" '"event":"idle","state":"on"' \$glava
sleep 0.5
"$SANDBOX/wall" 00ff00 > "$SANDBOX/set2" & two=\$!
wait_log "$SANDBOX/set2" set \$two
sleep 1
python3 -I "$SANDBOX/tone.py" "$SANDBOX/audio.fifo" & tone=\$!
wait_log "$SANDBOX/status.jsonl" '"event":"idle","state":"off"' \$glava
sleep 1
shoot "$SANDBOX/shot.png"
kill \$glava \$tone \$one \$two; wait
SH
    xvfb_run 640x480x24 bash "$SANDBOX/walls.sh" > /dev/null 2>&1
    run python3 -I -c 'import sys; from PIL import Image; print("%d,%d,%d" % Image.open(sys.argv[1]).convert("RGB").getpixel((5, 5)))' "$SANDBOX/shot.png"
    [ "$output" = "0,255,0" ] || { echo "behind the window: $output"; cat "$SANDBOX/glava.log" "$SANDBOX/status.jsonl"; return 1; }
}

@test "COLOR_MODE CHANNELS: the left channel in the palette's first color, the right in the second; one gradient with setmirror" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    local m
    for m in bars graph radial circle halo; do
        module_shot "$m" "400 300" -D COLOR_MODE=CHANNELS -D 'PALETTE=#ff0000, #0000ff' -D BLOOM=0 -D SMOKE=0 -D AMPLIFY=100 \
            -D C_RADIUS=60 -D BAR_OUTLINE_WIDTH=0
        shot_check "$m" <<'PY'
red  = [(x, y) for x in range(400) for y in range(300) if img.getpixel((x, y))[0] > 100 and img.getpixel((x, y))[2] < 40]
blue = [(x, y) for x in range(400) for y in range(300) if img.getpixel((x, y))[2] > 100 and img.getpixel((x, y))[0] < 40]
assert len(red) > 60 and len(blue) > 60, (sys.argv[2], len(red), len(blue))
# each on its own half of the window, whichever that is
side = lambda p: sum(x < 200 for x, y in p) / len(p)
assert abs(side(red) - side(blue)) > 0.95, (sys.argv[2], side(red), side(blue))
PY
    done
    module_shot vu "400 300" -D COLOR_MODE=CHANNELS -D 'PALETTE=#ff0000, #0000ff' -D LAYOUT=SIDE -D STYLE=LEDS -D BLOOM=0
    shot_check <<'PY'
r, g, b = (sum(img.getpixel((x, y))[i] for x in range(400) for y in range(300) if (x < 190) == left) for left, i in ((True, 2), (True, 0), (False, 2)))
assert r == 0 and g > 0 and b > 0, (r, g, b)
PY
    # one color a height again
    module_shot bars "400 300" -r 'setmirror true' -D COLOR_MODE=CHANNELS -D 'PALETTE=#ff0000, #0000ff' -D BLOOM=0 -D BAR_OUTLINE_WIDTH=0
    shot_check <<'PY'
assert any(min(img.getpixel((x, y))[0], img.getpixel((x, y))[2]) > 60 for x in range(400) for y in range(300))
PY
}

@test "setfullscreencheck covered pauses only under a fullscreen window over all of glava's; true wherever it is" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "sets root properties on its own Xvfb display"
    command -v xprop >/dev/null || skip "needs xprop"
    # a "fullscreen" window on the left half. Its shape leaves glava visible: a hidden glava pauses by itself
    cat > "$SANDBOX/full.py" <<'PY'
import ctypes, sys, time
x, e = ctypes.CDLL("libX11.so.6"), ctypes.CDLL("libXext.so.6")
V, U, I = ctypes.c_void_p, ctypes.c_ulong, ctypes.c_int
class Rect(ctypes.Structure):
    _fields_ = [("x", ctypes.c_short), ("y", ctypes.c_short), ("w", ctypes.c_ushort), ("h", ctypes.c_ushort)]
x.XOpenDisplay.restype = V
x.XDefaultRootWindow.restype = x.XCreateSimpleWindow.restype = U
x.XDefaultRootWindow.argtypes = [V]
x.XSync.argtypes = [V, I]
x.XCreateSimpleWindow.argtypes = [V, U, I, I, I, I, I, U, U]
x.XMapRaised.argtypes = [V, U]
e.XShapeCombineRectangles.argtypes = [V, U, I, I, I, ctypes.POINTER(Rect), I, I, I]
d = x.XOpenDisplay(None)
w = x.XCreateSimpleWindow(d, x.XDefaultRootWindow(d), 0, 0, 320, 480, 0, 0, 0)
e.XShapeCombineRectangles(d, w, 0, 0, 0, ctypes.byref(Rect(0, 470, 5, 5)), 1, 0, 0)
x.XMapRaised(d, w)
x.XSync(d, 0)
open(sys.argv[1], "w").write(hex(w))
time.sleep(60)
PY
    local id=$SANDBOX/full.id
    # whether frames were drawn in the two seconds after a step (FPS is printed once a second)
    local n="sleep 0.5; a=\$(grep -c 'FPS: ' '$SANDBOX/glava.log'); sleep 2.5; b=\$(grep -c 'FPS: ' '$SANDBOX/glava.log'); [ \$b -gt \$a ] && echo draws >> '$SANDBOX/seen' || echo paused >> '$SANDBOX/seen'"
    COMMAND_IDLE="-r 'setidle 0' -r 'setprintframes true' -r 'setfullscreencheck covered'" command_run \
        "SH:python3 '$SANDBOX/full.py' '$id' & full=\$!" \
        "SH:xprop -id \$(cat '$id') -f _NET_WM_STATE 32a -set _NET_WM_STATE _NET_WM_STATE_FULLSCREEN; xprop -root -f _NET_ACTIVE_WINDOW 32x -set _NET_ACTIVE_WINDOW \$(cat '$id')" \
        "SH:$n" '#request setgeometry 250 20 200 150' "SH:$n" '#request setgeometry 400 20 200 150' "SH:$n" \
        '#request setfullscreencheck true' "SH:$n" '#request setfullscreencheck sometimes' '#request setfullscreencheck false' \
        '#request setgeometry 10 20 200 150' "SH:$n" "SH:kill \$full"
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    # covered: under it, partly under it, beside it; true: beside it; false: under it
    [ "$(tr '\n' ' ' < "$SANDBOX/seen")" = "paused draws draws paused draws " ] || { cat "$SANDBOX/seen" "$SANDBOX/glava.log"; return 1; }
    grep -q '"sometimes" is not true, false or covered' "$SANDBOX/glava.log"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -r 'setfullscreencheck sometimes'
    [ "$status" -ne 0 ] && [[ $output == *"Invalid setfullscreencheck value: 'sometimes'"* ]] || { echo "$status: $output"; return 1; }
}

@test "SAMPLE_LOW_HZ and SAMPLE_HIGH_HZ: a tone stands where the limits put it, with and without the smoothing pass" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    local pass freq
    for pass in true false; do
        for freq in 1000 3000; do
            # setmirror: one spectrum, lows left; a small SAMPLE_SCALE spreads the frequencies nearly evenly
            SHOT_MODULE=bars SHOT_GEOMETRY="600 200" SHOT_SCREEN=640x480x24 SHOT_FREQ=$freq SHOT_PIXEL="0 0" SHOT_WAIT=1 \
                run gain_shot 0.5 -r 'setmirror true' -r "setsmoothpass $pass" -r 'setsmoothfactor 0.005' -D BAR_WIDTH=3 -D BAR_GAP=1 \
                -D BAR_OUTLINE_WIDTH=0 -D SAMPLE_SCALE=0.01 -D SAMPLE_LOW_HZ=500 -D SAMPLE_HIGH_HZ=4500 -D AMPLIFY=60
            [ "$status" -eq 0 ] || { echo "$output"; return 1; }
            shot_check $freq <<'PY'
heights = [sum(lit(x, y) > 60 for y in range(200)) for x in range(600)]
top = max(heights)
peak = [x for x in range(600) if heights[x] == top]
at, want = sum(peak) / len(peak) / 600, (int(sys.argv[2]) - 500) / 4000
assert top > 20 and abs(at - want) < 0.03, (sys.argv[2], top, at, want)
PY
        done
    done
}

@test "the cursor uniform: the pointer in gl_FragCoord's pixels, -1 -1 outside the window" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "moves the pointer of its own Xvfb display"
    command -v xdotool > /dev/null || skip "needs xdotool"
    need_shots
    local conf=$SANDBOX/cur where
    mkdir -p "$conf/cur"
    printf '#request mod cur\n' > "$conf/rc.glsl"
    cat > "$conf/cur/1.frag" <<'GLSL'
in vec4 gl_FragCoord;
#request uniform "cursor" cursor
uniform vec2 cursor;
out vec4 fragment;
void main() {
    fragment = cursor == vec2(-1.0) ? vec4(0, 0, 1, 1)
        : distance(cursor, gl_FragCoord.xy) < 5.0 ? vec4(1, 1, 1, 1) : vec4(0, 0, 0, 1);
}
GLSL
    for where in "90 50" "400 300"; do
        cat > "$SANDBOX/cur.sh" <<SH
GLAVA_WM_WAIT=0 timeout 20 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" --config-dir "$conf" -r 'setgeometry 10 20 200 150' \
    -r 'setidle 0' -r 'setprintframes true' > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
# glava runs by now: a server whose last client leaves resets, and the pointer with it
wait_frames "$SANDBOX/glava.log" 1 \$glava && xdotool mousemove $where && sleep 0.5 && shoot "$SANDBOX/shot.png"
kill \$glava
wait
SH
        command rm -f "$SANDBOX/shot.png"
        xvfb_run 640x480x24 bash "$SANDBOX/cur.sh"
        shot_check "$where" <<'PY'
# the shot is the whole screen or the window alone: find the window by its size
dx, dy = (0, 0) if img.size == (200, 150) else (10, 20)
if sys.argv[2] == "90 50":
    white = [(x, y) for x in range(200) for y in range(150) if img.getpixel((x + dx, y + dy)) == (255, 255, 255)]
    assert white, "no spot"
    x, y = (sum(p[i] for p in white) / len(white) for i in (0, 1))
    assert abs(x - 80) < 1 and abs(y - 30) < 1, (x, y)
else:
    assert img.getpixel((dx + 100, dy + 75)) == (0, 0, 255), img.getpixel((dx + 100, dy + 75))
PY
    done
}

@test "setfifoformat and setfifochannels: a bad one is an error, at the start and on the pipe; good ones apply on a reload" {
    local r
    for r in 'setfifoformat s8|Invalid FIFO sample format: .s8.' 'setfifochannels 0|Invalid FIFO channel count: 0' \
             'setfifochannels 9|Invalid FIFO channel count: 9'; do
        run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -r "${r%%|*}"
        [ "$status" -ne 0 ] && [[ $output =~ ${r#*|} ]] || { echo "$status: $output"; return 1; }
    done
    [ "$DISPLAY_MODE" = xvfb ] || skip "the rest needs its own Xvfb display"
    command_run '#request setfifoformat u8' '#request setfifochannels 12' '#request setfifoformat float' '#request setfifochannels 1' '#reload'
    [ -f "$SANDBOX/alive" ] || { cat "$SANDBOX/glava.log"; return 1; }
    grep -q '"u8" is none of' "$SANDBOX/glava.log" && grep -q 'setfifochannels: 12 is out of range' "$SANDBOX/glava.log" \
        && grep -q '"event":"reload"' "$SANDBOX/status.jsonl" || { cat "$SANDBOX/glava.log" "$SANDBOX/status.jsonl"; return 1; }
}

@test "a tone shows at its own frequency only, not also at half the sample rate less it" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    local freq
    # at 44100 Hz: 20050 Hz used to fill the bar for 2000 Hz, and the other way round
    for freq in 2000 8000 20050; do
        SHOT_MODULE=bars SHOT_GEOMETRY="600 200" SHOT_SCREEN=640x480x24 SHOT_FREQ=$freq SHOT_PIXEL="0 0" SHOT_WAIT=1 \
            run gain_shot 0.5 -r 'setmirror true' -r 'setsmoothfactor 0.005' -D BAR_WIDTH=3 -D BAR_GAP=1 -D BAR_OUTLINE_WIDTH=0 \
            -D SAMPLE_SCALE=0.01 -D SAMPLE_HIGH_HZ=22050 -D AMPLIFY=60
        [ "$status" -eq 0 ] || { echo "$output"; return 1; }
        shot_check $freq <<'PY'
f = int(sys.argv[2])
heights = [sum(lit(x, y) > 60 for y in range(200)) for x in range(600)]
near = lambda hz: max(heights[max(0, int(hz / 22050 * 600) - 12):int(hz / 22050 * 600) + 13])
assert near(f) > 20 and near(22050 - f) < near(f) / 10, (f, near(f), near(22050 - f), max(heights))
PY
    done
}

@test "the uniform source last: what the same pass drew the frame before, empty at first and after a resize; not for the last pass" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    local d=$USERDIR/lastprobe
    mkdir -p "$d"
    # every frame adds one red step until half, and green where the picture before was not its own
    cat > "$d/1.frag" <<'GLSL'
#request uniform "last" before
uniform sampler2D before;
in vec4 gl_FragCoord;
out vec4 fragment;
void main() {
    vec4 b = texelFetch(before, ivec2(gl_FragCoord.xy), 0);
    fragment = vec4(min(b.r + 1.0 / 255.0, 0.5), b.a == 0.0 && b.r > 0.0 ? 1.0 : b.g, b.b, 1.0);
}
GLSL
    printf '#request uniform "prev" p\nuniform sampler2D p;\nin vec4 gl_FragCoord;\nout vec4 fragment;\nvoid main() { fragment = vec4(texelFetch(p, ivec2(gl_FragCoord.xy), 0).rgb, 1.0); }\n' > "$d/2.frag"
    SHOT_MODULE=lastprobe SHOT_GEOMETRY="200 100" SHOT_PIXEL="50 50" SHOT_WAIT=2 run gain_shot 0.5
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    shot_check <<'PY'
for p in ((5, 5), (100, 50), (190, 90)):
    r, g, b = img.getpixel(p)
    assert abs(r - 128) <= 1 and g == 0 and b == 0, (p, (r, g, b))
PY
    command rm "$d/2.frag"
    printf 'out vec4 fragment;\n#request uniform "last" before\nuniform sampler2D before;\nvoid main() { fragment = texelFetch(before, ivec2(0), 0); }\n' > "$d/1.frag"
    run on_display timeout 30 "$GLAVA" "${AUDIO[@]}" --check -m lastprobe
    [ "$status" -ne 0 ] && [[ $output == *"1.frag: the uniform source 'last' needs a pass after this one"* ]] || { echo "$status: $output"; return 1; }
}

@test "the uniform source half: the same pass drawn first at half the window's size, in any pass, at an odd size" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    local d=$USERDIR/halfprobe op
    mkdir -p "$d"
    # the half picture is red where its own pixels say it is half as large, and green marks its right half; both passes
    # read theirs, the last adds to what the first drew. Blue: the picture was read while it was being drawn
    cat > "$d/1.frag" <<'GLSL'
#request uniform "half" small
uniform sampler2D small;
uniform bool _HALF_PASS;
#request uniform "screen" screen
uniform ivec2 screen;
in vec4 gl_FragCoord;
out vec4 fragment;
void main() {
    if (_HALF_PASS) {
        bool inside = all(lessThan(gl_FragCoord.xy, vec2((screen + 1) / 2)));
        fragment = vec4(inside ? 0.5 : 0.0, gl_FragCoord.x * 4.0 > float(screen.x) ? 0.5 : 0.0, 0.0, 0.5);
        return;
    }
    vec4 h = texture(small, gl_FragCoord.xy / vec2(screen));
    fragment = vec4(h.rg, textureSize(small, 0) == (screen + 1) / 2 ? 0.0 : 1.0, 1.0);
}
GLSL
    sed -e 's/^void main() {/#request uniform "prev" p\nuniform sampler2D p;\n&/' \
        -e 's/^    fragment = vec4(h.rg.*/    fragment = vec4(texelFetch(p, ivec2(gl_FragCoord.xy), 0).rgb * 0.5 + vec3(h.rg * 0.5, 0.0), 1.0);/' "$d/1.frag" > "$d/2.frag"
    for op in none native; do
        SHOT_MODULE=halfprobe SHOT_GEOMETRY="201 101" SHOT_SCREEN=320x240x24 SHOT_PIXEL="50 50" run gain_shot 0.5 -r "setopacity $op"
        [ "$status" -eq 0 ] || { echo "$op: $output"; return 1; }
        shot_check <<'PY'
for p, want in (((3, 3), (128, 0, 0)), ((90, 97), (128, 0, 0)), ((110, 50), (128, 128, 0)), ((200, 100), (128, 128, 0))):
    got = img.getpixel(p)
    assert all(abs(a - b) <= 2 for a, b in zip(got, want)), (p, got, want)
PY
    done
}

@test "waterfall: a pulse a second stands SCROLL_SPEED pixels apart, in the tone's own column, whatever the frame rate" {
    [ "$DISPLAY_MODE" = xvfb ] || skip "measures pixels on its own Xvfb display"
    need_shots
    local rate
    for rate in 0 15; do
        cat > "$SANDBOX/fall.sh" <<SH
timeout 20 python3 -I -c '
import math, os, struct, time
fd = os.open("$SANDBOX/audio.fifo", os.O_WRONLY)
rate, t, start = 22050, 0, time.time()
try:
    while True:
        b = b"".join(struct.pack("<h", int(16000 * math.sin(2 * math.pi * 1500 * n / rate)) if n % rate < rate * 0.3 else 0) * 2
                     for n in range(t, t + 512))
        os.write(fd, b)
        t += 512
        time.sleep(max(0, start + t / rate - time.time()))
except BrokenPipeError:
    pass
' &
writer=\$!
GLAVA_WM_WAIT=0 timeout 20 "$GLAVA" -a fifo -s "$SANDBOX/audio.fifo" -m waterfall -r 'setgeometry 0 0 300 260' -r 'setidle 0' \
    -r 'setprintframes true' -r 'setframerate $rate' -D SCROLL_SPEED=50 -D FADE=0 -D 'PALETTE=#ffffff' -D LEVEL_FLOOR=40 \
    -D SAMPLE_HIGH_HZ=3000 -D SAMPLE_SCALE=0.01 > "$SANDBOX/glava.log" 2>&1 &
glava=\$!
. "$SRCDIR/tests/shoot.bash"
wait_frames "$SANDBOX/glava.log" 5 \$glava && shoot "$SANDBOX/shot.png"
kill \$glava \$writer 2>/dev/null
wait
SH
        command rm -f "$SANDBOX/shot.png"
        xvfb_run 640x480x24 bash "$SANDBOX/fall.sh"
        shot_check $rate <<'PY'
on = [lit(150, y) > 128 for y in range(260)]
starts = [y for y in range(1, 260) if on[y - 1] and not on[y]] # a pulse's beginning is its lowest row
steps = [b - a for a, b in zip(starts, starts[1:])]
assert len(steps) >= 2 and all(abs(s - 50) <= 6 for s in steps), (sys.argv[2], starts)
assert not any(lit(x, y) > 128 for x in (30, 270) for y in range(260)), "lit outside the tone's column"
PY
    done
}
