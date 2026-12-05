#!/usr/bin/env bats
# Runs the C unit tests meson builds next to glava (tests/*_test.c), so
# `just test` covers them too: the FIFO audio backend against a real FIFO,
# and the shader #version scanner. None needs a window.

run_unit() {
    local bin
    bin=$(dirname "${GLAVA:?GLAVA must point to the built glava binary}")/$1
    [[ -x $bin ]] || skip "$1 is not built next to $GLAVA"
    run timeout 60 "$bin"
    echo "$output"
    [ "$status" -eq 0 ]
}

@test "FIFO audio backend" { run_unit fifo_test; }

@test "shader #version scanner" { run_unit glsl_version_test; }
