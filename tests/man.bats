#!/usr/bin/env bats
# docs/glava.1: lint, and coverage of the options and requests; the release version (VERSION, tools/version.sh)

load helpers

setup()    { glava_setup; }
teardown() { glava_teardown; }

MAN=${SRCDIR:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)}/docs/glava.1

# The page rendered to plain text, hyphens as typed
man_text() {
    groff -man -Tutf8 -P -cbou "$MAN" 2>/dev/null | sed 's/\xe2\x80\x90/-/g; s/\xe2\x88\x92/-/g'
}

@test "man page renders without groff warnings" {
    command -v groff >/dev/null || skip "groff not installed"
    run groff -man -ww -z "$MAN"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "man page documents every long option" {
    command -v groff >/dev/null || skip "groff not installed"
    local text
    text=$(man_text)
    for o in $("$GLAVA" --list=options | cut -f1); do
        [[ $text == *"$o"* ]] || { echo "$o missing from glava.1"; return 1; }
    done
}

@test "man page documents every request" {
    command -v groff >/dev/null || skip "groff not installed"
    local text
    text=$(man_text)
    for r in $("$GLAVA" --list=requests | cut -f1); do
        grep -qw -- "$r" <<< "$text" || { echo "$r missing from glava.1"; return 1; }
    done
}

@test "man page documents every --list kind" {
    command -v groff >/dev/null || skip "groff not installed"
    local text
    text=$(man_text)
    # the kinds as glava names them (its error for an unknown kind lists them all)
    local kinds
    kinds=$("$GLAVA" --list=nosuch 2>&1 | sed -n 's/.*(\(.*\)).*/\1/p' | tr -d ',')
    [ -n "$kinds" ] || { echo "no kinds from: $("$GLAVA" --list=nosuch 2>&1)"; return 1; }
    for k in $kinds; do
        grep -qw -- "$k" <<< "$text" || { echo "$k missing"; return 1; }
    done
}

@test "man page version matches the newest CHANGELOG release" {
    local version
    version=$(grep -m1 -oE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$SRCDIR/CHANGELOG.md" | tr -d '#[] ')
    [ -n "$version" ] || skip "no release in CHANGELOG.md"
    head -1 "$MAN" | grep -qF "\"glava $version\"" || { head -1 "$MAN"; echo "expected glava $version"; return 1; }
}

@test "VERSION matches the newest CHANGELOG release" {
    local version
    version=$(grep -m1 -oE '^## \[[0-9]+\.[0-9]+\.[0-9]+\]' "$SRCDIR/CHANGELOG.md" | tr -d '#[] ')
    [ -n "$version" ] || skip "no release in CHANGELOG.md"
    [ "$(cat "$SRCDIR/VERSION")" = "$version" ] || { echo "VERSION $(cat "$SRCDIR/VERSION"), CHANGELOG $version"; return 1; }
}

@test "outside a git checkout the version comes from VERSION" {
    local tree=$BATS_TEST_TMPDIR/tree
    mkdir -p "$tree/tools"
    cp "$SRCDIR/tools/version.sh" "$tree/tools/"
    cp "$SRCDIR/VERSION" "$tree/"
    run "$tree/tools/version.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "v$(cat "$SRCDIR/VERSION")" ]
}

@test "in this checkout the version is git describe" {
    [ -e "$SRCDIR/.git" ] || skip "not a git checkout"
    git -C "$SRCDIR" describe --tags >/dev/null 2>&1 || skip "no tags"
    run "$SRCDIR/tools/version.sh"
    [ "$output" = "$(git -C "$SRCDIR" describe --tags)" ]
}
