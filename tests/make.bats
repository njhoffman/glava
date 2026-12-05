#!/usr/bin/env bats
# The compatibility Makefile: a dry run writes nothing and never touches a meson build directory

ROOT=${SRCDIR:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)}

setup() {
    command -v make >/dev/null || skip "make is not installed"
    WORK=$(mktemp -d "${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}}/make.XXXXXX")
    cp "$ROOT/Makefile" "$WORK/"
    mkdir "$WORK/build" && touch "$WORK/build/sentinel"
    cd "$WORK" || return 1
}

teardown() { cd / && rm -rf "$WORK"; }

@test "make -n writes nothing (the old Makefile wrote build_state while parsing)" {
    run make -n
    [ "$status" -eq 0 ]
    [ ! -e build_state ] && [ ! -e build-make ] || { ls -A; return 1; }
    [ "$(ls -A "$WORK/build")" = sentinel ]
}

@test "the Makefile builds in build-make/, never build/ (the old one ran rm -rf build)" {
    local target
    for target in all "BUILD=debug INSTALL=standalone" install clean; do
        # shellcheck disable=SC2086
        run make -n $target
        [ "$status" -eq 0 ] || { echo "make -n $target: $output"; return 1; }
        [[ $output != *"rm -rf 'build'"* && $output != *"rm -rf build "* && $output != *" build/"* ]] \
            || { echo "make -n $target names build/: $output"; return 1; }
    done
    run make -n all
    [[ $output == *"build-make"* ]]
}

@test "BUILD and INSTALL map to meson options; others warn" {
    run make -n BUILD=debug INSTALL=standalone
    [[ $output == *"--buildtype=debug"* && $output == *"-Dstandalone=true"* ]] || { echo "$output"; return 1; }
    run make -n BUILD=fast
    [[ $output == *"ignoring BUILD=fast"* ]] || { echo "$output"; return 1; }
}

@test "PREFIX sets meson's --prefix (default /usr), and a change sets the build up again" {
    run make -n
    [[ $output == *"--prefix=/usr"* ]] || { echo "$output"; return 1; }
    run make -n PREFIX=/opt/glava
    [[ $output == *"--prefix=/opt/glava"* && $output == *"|/opt/glava|"* ]] || { echo "$output"; return 1; }
}
