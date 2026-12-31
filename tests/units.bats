#!/usr/bin/env bats
# Runs the C unit tests meson builds next to glava (tests/*_test.c), so
# `just test` covers them too: the FIFO audio backend against a real FIFO,
# the shader #version scanner and --status-fd's JSON lines. None needs a window.

run_unit() {
    local bin
    bin=$(dirname "${GLAVA:?GLAVA must point to the built glava binary}")/$1
    [[ -x $bin ]] || skip "$1 is not built next to $GLAVA"
    run timeout 60 "$bin"
    echo "$output"
    [ "$status" -eq 0 ]
    # the TAP plan (1..N, first or last) matches the results: meson's TAP parser fails the test otherwise
    local plan results
    plan=$(grep -xE '1\.\.[0-9]+' <<< "$output" | head -1)
    results=$(grep -cE '^(not )?ok [0-9]+' <<< "$output")
    [ "$plan" = "1..$results" ] || { echo "plan '$plan', $results results"; return 1; }
}

@test "FIFO audio backend" {
    # meson test runs fifo_test itself, alone (is_parallel: false), since load delays its reader thread;
    # this suite runs beside the render tests, so it only runs fifo_test outside meson (bats directly)
    [[ -z ${MESON_TEST_ITERATION:-} ]] || skip "meson test runs fifo_test on its own"
    run_unit fifo_test
}

@test "shader #version scanner" { run_unit glsl_version_test; }
@test "settings with an unknown word" { run_unit glsl_words_test; }

@test "shader preprocessor: colors, requests, comments, line numbers" { run_unit glsl_ext_test; }

@test "band levels and beat onsets" { run_unit bands_test; }

@test "X images OpenGL cannot take, as RGBA" { run_unit ximage_test; }

@test "the options the OBS source passes to GLava" { run_unit obs_options_test; }

@test "setautogain's peak follower" { run_unit autogain_test; }

@test "--status-fd event lines" { run_unit status_test; }

@test "libglava.so does not need an executable stack, so it can be dlopened (glibc 2.41+, OBS)" {
    command -v readelf >/dev/null || skip "needs readelf"
    local lib
    lib=$(dirname "$GLAVA")/libglava.so
    [ -f "$lib" ] || skip "no libglava.so next to $GLAVA"
    # clang builds use blocks, not trampolines; the C runtime's .comment says GCC in them too
    local comment
    comment=$(readelf -p .comment "$lib" 2>/dev/null)
    if [[ $comment != *"clang version"* && $comment == *GCC* ]] && ! "${CC:-gcc}" -Q --help=common 2>/dev/null \
            | grep -q -- '-ftrampoline-impl='; then
        skip "GCC before 14 puts trampolines on the stack"
    fi
    run readelf -lW "$lib"
    local stack
    stack=$(awk '$1 == "GNU_STACK" { print $NF == "0x10" ? $(NF - 1) : $NF }' <<< "$output")
    [ "$stack" = RW ] || { echo "GNU_STACK flags: $stack"; return 1; }
    # a sanitizer build's library needs the sanitizer runtime that only an instrumented program brings
    # (clang's is linked into executables): python cannot load it, whatever its stack
    if readelf -sW --dyn-syms "$lib" 2>/dev/null | grep -qE 'UND __asan_init'; then
        return 0
    fi
    run python3 -I -c 'import ctypes, sys; ctypes.CDLL(sys.argv[1])' "$lib"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "an install finds its private libglava.so (RUNPATH to libdir/glava, under any prefix)" {
    command -v readelf >/dev/null && command -v meson >/dev/null || skip "needs readelf and meson"
    local build stage prefix libdir bin
    build=$(dirname "$GLAVA")
    [ -f "$build/build.ninja" ] || skip "$GLAVA is not in a meson build directory"
    prefix=$(meson introspect "$build" --buildoptions | python3 -c 'import json,sys; print(next(o["value"] for o in json.load(sys.stdin) if o["name"] == "prefix"))')
    libdir=$(meson introspect "$build" --buildoptions | python3 -c 'import json,sys; print(next(o["value"] for o in json.load(sys.stdin) if o["name"] == "libdir"))')
    stage=$(mktemp -d)
    run meson install -C "$build" --destdir "$stage" --no-rebuild --quiet
    bin=$stage$prefix/bin/glava
    [ -x "$bin" ] || { rm -rf "$stage"; echo "$output"; skip "this build does not install a glava binary"; }
    run readelf -d "$bin"
    rm -rf "$stage"
    [[ $output == *"runpath: [$prefix/$libdir/glava]"* ]] || { echo "$output"; return 1; }
}
