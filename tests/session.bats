#!/usr/bin/env bats
# The systemd user unit and the XDG autostart entry meson generates from dist/ (glava -d on the desktop)

load helpers

setup() {
    glava_setup
    BUILD=$(dirname "$GLAVA")
    [ -f "$BUILD/glava.service" ] || skip "$GLAVA is not in a meson build directory"
    BINDIR=$(meson introspect "$BUILD" --buildoptions 2>/dev/null | python3 -c '
import json, sys
o = {x["name"]: x["value"] for x in json.load(sys.stdin)}
print(o["prefix"] + "/" + o["bindir"])') || skip "needs meson introspect"
}
teardown() { glava_teardown; }

@test "the unit and the autostart entry run this build's installed glava on the desktop" {
    grep -qx "ExecStart=$BINDIR/glava -d" "$BUILD/glava.service"
    grep -qx "Exec=$BINDIR/glava -d" "$BUILD/glava-autostart.desktop"
    ! grep -q '@[A-Z]*@' "$BUILD/glava.service" "$BUILD/glava-autostart.desktop" || return 1
}

@test "the unit restarts on a failure but not on a configuration error (glava's exit status 2)" {
    local config
    config=$(sed -n 's/^#define GLAVA_EXIT_CONFIG \([0-9]*\)$/\1/p' "$SRCDIR/glava/glava.h")
    [ -n "$config" ]
    grep -qx 'Restart=on-failure' "$BUILD/glava.service"
    grep -qx "RestartPreventExitStatus=$config" "$BUILD/glava.service"
}

@test "systemd-analyze accepts the unit" {
    command -v systemd-analyze >/dev/null || skip "needs systemd-analyze"
    # a copy that runs the built glava: the install path need not exist yet
    sed "s|^ExecStart=.*|ExecStart=$GLAVA -d|" "$BUILD/glava.service" > "$SANDBOX/glava.service"
    run systemd-analyze verify --man=no "$SANDBOX/glava.service"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; return 1; }
}

@test "desktop-file-validate accepts the autostart entry" {
    command -v desktop-file-validate >/dev/null || skip "needs desktop-file-validate"
    run desktop-file-validate "$BUILD/glava-autostart.desktop"
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; return 1; }
}
