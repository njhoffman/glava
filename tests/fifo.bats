#!/usr/bin/env bats
# Runs tests/fifo_test.c (built next to glava as fifo_test): the FIFO audio
# backend against a real FIFO, without a window.

@test "FIFO audio backend" {
    local bin
    bin=$(dirname "${GLAVA:?GLAVA must point to the built glava binary}")/fifo_test
    [[ -x $bin ]] || skip "fifo_test is not built next to $GLAVA"
    run timeout 60 "$bin"
    echo "$output"
    [ "$status" -eq 0 ]
}
