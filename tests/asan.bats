#!/usr/bin/env bats
# Memory errors in shader and request processing, under AddressSanitizer.
# Needs a standalone ASan build: `just test-asan` builds build-asan/ and sets
# GLAVA_ASAN; without it every test skips.
#
# Requests are processed before the window is created, so ending the list with
# an unknown request makes glava exit right after the others were handled:
# no window, no GL context needed.

load helpers

setup() {
    [[ -n ${GLAVA_ASAN:-} && -x $GLAVA_ASAN ]] || skip "set GLAVA_ASAN to an ASan build (just test-asan)"
    GLAVA=$GLAVA_ASAN glava_setup
    [ "$STANDALONE" = 1 ] || skip "needs a standalone build"
    # The request handlers are nested functions whose trampolines need an
    # executable stack, which ASan's fake stack is not.
    export ASAN_OPTIONS=detect_leaks=1:detect_stack_use_after_return=0:exitcode=86
}
teardown() { if [[ -n ${SANDBOX:-} ]]; then glava_teardown; fi; }

refute_asan() {
    [[ $output != *AddressSanitizer* ]] || { echo "$output"; return 1; }
    [ "$status" -ne 86 ]
}

@test "several requests reuse one glsl_ext without a double free (upstream #150)" {
    run timeout 30 "$GLAVA_ASAN" -r 'setmirror false' -r 'setmirror true' -r 'setopacity none' -r 'nosuchrequest'
    refute_asan
    [ "$status" -eq 2 ]
    [[ $output == *"unknown request type 'nosuchrequest'"* ]]
}

@test "-m with further requests does not crash (upstream #147)" {
    run timeout 30 "$GLAVA_ASAN" -m bars -r 'setmirror false' -r 'nosuchrequest'
    refute_asan
    [ "$status" -eq 2 ]
    [[ $output == *"unknown request type 'nosuchrequest'"* ]]
}

@test "a user entry with includes, then requests" {
    printf '#request setmirror true\n' > "$USERDIR/extra.glsl"
    printf '#request mod wave\n#include "extra.glsl"\n#request setopacity none\n' > "$USERDIR/mine.glsl"
    run timeout 30 "$GLAVA_ASAN" -e mine.glsl -r 'setmirror false' -r 'nosuchrequest'
    refute_asan
    [ "$status" -eq 2 ]
    [[ $output == *"unknown request type 'nosuchrequest'"* ]]
}

@test "an #include cycle is a configuration error, not a crash" {
    printf '#include "b.glsl"\n' > "$USERDIR/a.glsl"
    printf '#include "a.glsl"\n' > "$USERDIR/b.glsl"
    run timeout 30 "$GLAVA_ASAN" -e a.glsl --check
    refute_asan
    [ "$status" -eq 2 ]
    [[ $output == *"nested over 32 deep"* ]]
}


@test "a full run of every module leaks nothing (shader loading, disabled stages, teardown)" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    mkfifo "$SANDBOX/audio.fifo"
    for mod in bars radial graph wave circle vu halo waterfall; do
        GLAVA_WM_WAIT=0 GLAVA_BENCH_FRAMES=5 GLAVA_BENCH_WARMUP=1 run xvfb-run -a -s "-screen 0 640x480x24" \
            timeout 120 "$GLAVA_ASAN" -a fifo -s "$SANDBOX/audio.fifo" -r 'setgeometry 0 0 200 150' -m "$mod"
        refute_asan || { echo "module $mod"; return 1; }
        [ "$status" -eq 0 ] || { echo "module $mod, status $status: $output"; return 1; }
    done
}

@test "a SIGUSR1 reload (renderer and window destroyed and made again) leaks nothing, and TERM ends it" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    mkfifo "$SANDBOX/audio.fifo"
    cat > "$SANDBOX/reload.sh" <<'SH'
GLAVA_WM_WAIT=0 "$1" -a fifo -s "$2/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setidle 0' &
pid=$!
sleep 6
kill -USR1 $pid; sleep 5
kill -USR1 $pid; sleep 5
kill -TERM $pid
wait $pid
echo "status $?"
SH
    run xvfb-run -a -s "-screen 0 640x480x24" timeout 120 bash "$SANDBOX/reload.sh" "$GLAVA_ASAN" "$SANDBOX"
    [[ $output != *AddressSanitizer* ]] || { echo "$output"; return 1; }
    [[ $output == *"status 0"* ]] || { echo "$output"; return 1; }
    run grep -c "reloading" <<< "$output"
    [ "$output" = 2 ] || { echo "$output reloads"; return 1; }
}

@test "a soft reload that fails to compile, then one that works, leaks nothing" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    mkfifo "$SANDBOX/audio.fifo" "$SANDBOX/stdin.fifo"
    cat > "$SANDBOX/reload.sh" <<'SH'
GLAVA_WM_WAIT=0 "$1" -a fifo -s "$2/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setidle 0' --pipe=fg \
    < "$2/stdin.fifo" &
pid=$!
exec 5> "$2/stdin.fifo"
sleep 6
printf '#request setgeometry 0 0 300 200\n#define BAR_WIDTH abc\n#reload\n' >&5; sleep 5
printf '#define BAR_WIDTH 3\n#reload\n' >&5; sleep 5
kill -TERM $pid
exec 5>&-
wait $pid
echo "status $?"
SH
    run xvfb-run -a -s "-screen 0 640x480x24" timeout 120 bash "$SANDBOX/reload.sh" "$GLAVA_ASAN" "$SANDBOX"
    [[ $output != *AddressSanitizer* ]] || { echo "$output"; return 1; }
    [[ $output == *"status 0"* ]] || { echo "$output"; return 1; }
    [[ $output == *"Reload failed: 1 shader did not compile"* ]] || { echo "$output"; return 1; }
}

@test "soft reloads that fail on configuration errors (glava_config_abort's longjmp) free everything, then one works" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    mkfifo "$SANDBOX/audio.fifo" "$SANDBOX/stdin.fifo"
    mkdir -p "$SANDBOX/conf"
    printf '#request mod bars\n' > "$SANDBOX/conf/rc.glsl"
    cat > "$SANDBOX/reload.sh" <<'SH'
GLAVA_WM_WAIT=0 "$1" -a fifo -s "$2/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setidle 0' --pipe=fg \
    --config-dir "$2/conf" < "$2/stdin.fifo" &
pid=$!
exec 5> "$2/stdin.fifo"
sleep 6
# in a shader stage: a bad color, then a binding with no default (inside an #include)
printf '#define COLOR #zz\n#reload\n' >&5; sleep 4
printf '#define BAR_WIDTH @nosuch_\n#reload\n' >&5; sleep 4
# before the window is taken: a request rc.glsl gained since the start, which its handler refuses
printf '#request setopacity "bogus"\n' >> "$2/conf/rc.glsl"
printf '#reload\n' >&5; sleep 4
printf '#request mod bars\n' > "$2/conf/rc.glsl"
printf '#define BAR_WIDTH 3\n#reload\n' >&5; sleep 4
kill -TERM $pid
exec 5>&-
wait $pid
echo "status $?"
SH
    run xvfb-run -a -s "-screen 0 640x480x24" timeout 120 bash "$SANDBOX/reload.sh" "$GLAVA_ASAN" "$SANDBOX"
    [[ $output != *AddressSanitizer* ]] || { echo "$output"; return 1; }
    [[ $output == *"status 0"* ]] || { echo "$output"; return 1; }
    run grep -c "Reload failed: the configuration has an error" <<< "$output"
    [ "$output" = 3 ] || { echo "failed reloads: $output"; return 1; }
}

@test "#expand at the most averaging frames (16) stays inside its buffer" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    mkfifo "$SANDBOX/audio.fifo"
    local conf=$SANDBOX/avg16
    mkdir -p "$conf"
    sed 's/^#request setavgframes .*/#request setavgframes 16/' "$SRCDIR/shaders/glava/smooth_parameters.glsl" \
        > "$conf/smooth_parameters.glsl"
    echo '#request mod bars' > "$conf/rc.glsl"
    GLAVA_WM_WAIT=0 run xvfb-run -a timeout 120 "$GLAVA_ASAN" -a fifo -s "$SANDBOX/audio.fifo" --check -v \
        --config-dir "$conf"
    refute_asan
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "$status: $output"; return 1; }
}

@test "18 s of random --pipe lines and reloads (tests/pipe_fuzz.py; GLAVA_FUZZ_SEED for other ones)" {
    command -v xvfb-run >/dev/null 2>&1 || skip "needs xvfb-run"
    mkfifo "$SANDBOX/audio.fifo"
    GLAVA_WM_WAIT=0 run xvfb-run -a -s "-screen 0 640x480x24" timeout -k 5 110 \
        python3 -I "$SRCDIR/tests/pipe_fuzz.py" "$GLAVA_ASAN" "$SANDBOX/audio.fifo" 18 "${GLAVA_FUZZ_SEED:-1}"
    [[ $output != *AddressSanitizer* && $output != *LeakSanitizer* && $status -eq 0 ]] || { tail -n 60 <<< "$output"; return 1; }
    # it got as far as reloading, and some went through
    [[ $output =~ lines,\ ([0-9]+)\ reloads ]] && (( BASH_REMATCH[1] >= 3 )) || { tail -n 20 <<< "$output"; return 1; }
    echo "# ${output##*$'\n'}" >&3
}

@test "the shader preprocessor on 20000 random inputs (tests/glsl_ext_test.c; GLAVA_FUZZ_SEED for other ones)" {
    local bin
    bin=$(dirname "$GLAVA_ASAN")/glsl_ext_test
    [ -x "$bin" ] || skip "glsl_ext_test is not built next to $GLAVA_ASAN"
    run timeout 100 "$bin" --fuzz 20000 "${GLAVA_FUZZ_SEED:-1}"
    refute_asan
    [ "$status" -eq 0 ] && [[ $output == *"20000 inputs"* ]] || { tail -n 40 <<< "$output"; return 1; }
}

@test "a setbufsize, or a scaled one, that is not a power of two stays inside the audio buffer" {
    command -v xvfb-run >/dev/null || skip "needs xvfb-run"
    mkfifo "$SANDBOX/audio.fifo"
    cat > "$SANDBOX/sizes.sh" <<'SH'
exec 9<> "$2/audio.fifo"
head -c 60000 /dev/urandom >&9
for size in "1000 1" "4095 1" "6000 1" "8192 3"; do
    GLAVA_WM_WAIT=0 timeout -s TERM 3 "$1" -a fifo -s "$2/audio.fifo" -r 'setgeometry 0 0 200 150' -r 'setidle 0' \
        -r "setbufsize ${size% *}" -r "setbufscale ${size#* }" -r 'setsamplesize 256' -m bars
done
SH
    run xvfb-run -a bash "$SANDBOX/sizes.sh" "$GLAVA_ASAN" "$SANDBOX"
    [[ $output != *"ERROR: AddressSanitizer"* && $output != *"No entry file"* ]] || { echo "$output"; return 1; }
}
