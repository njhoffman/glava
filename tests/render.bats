#!/usr/bin/env bats
# Shader compilation and rendering. Opens a window, so it runs only with
# GLAVA_TEST_RENDER=1 (and a standalone build, which finds shaders in-tree).

load helpers

setup() {
    [ "${GLAVA_TEST_RENDER:-}" = 1 ] || skip "opens a window; set GLAVA_TEST_RENDER=1"
    glava_setup
    [ "$STANDALONE" = 1 ] || skip "needs a standalone build"
}
teardown() { if [[ -n ${SANDBOX:-} ]]; then glava_teardown; fi; }

# Render a few frames of module $1 from the user config; GLAVA_BENCH ends the run
render_user_module() {
    "$GLAVA" --copy-config >/dev/null
    GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run timeout 60 "$GLAVA" -m "$1" \
        -r 'setgeometry 0 0 200 150' -r 'setswap 0'
    [[ $output != *"compilation failed"* ]] || { echo "$output"; return 1; }
    [ "$status" -eq 0 ]
    [[ $output == *'GLAVA_BENCH {"frames": 10'* ]]
}

@test "a user module that declares its own #version compiles (upstream #261)" {
    mkdir -p "$USERDIR/redmod"
    printf '#version 330 core\nout vec4 fragColor;\nvoid main() {\n    fragColor = vec4(1.0, 0.0, 0.0, 1.0);\n}\n' \
        > "$USERDIR/redmod/1.frag"
    render_user_module redmod
}

@test "a user module without #version still compiles" {
    mkdir -p "$USERDIR/plainmod"
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(0.0, 1.0, 0.0, 1.0); }\n' > "$USERDIR/plainmod/1.frag"
    render_user_module plainmod
}

@test "an entry that never sets setxwintype opens a window (no NULL window type)" {
    "$GLAVA" --copy-config >/dev/null
    printf '#request mod bars\n' > "$USERDIR/minimal.glsl"
    GLAVA_BENCH_FRAMES=10 GLAVA_BENCH_WARMUP=2 run timeout 60 "$GLAVA" -e minimal.glsl \
        -r 'setgeometry 0 0 200 150' -r 'setswap 0'
    [ "$status" -eq 0 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *'GLAVA_BENCH {"frames": 10'* ]]
}
