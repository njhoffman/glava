#!/usr/bin/env bats
# tools/ci.sh dist, the release tarball: the checks it makes before building (the build itself is CI's dist job)

ROOT=${SRCDIR:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)}

setup() {
    command -v git >/dev/null || skip "git is not installed"
    [[ -e $ROOT/.git ]] || skip "needs a git checkout of glava"
    WORK=$(mktemp -d "${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}}/dist.XXXXXX")
    git clone -q --no-tags "$ROOT" "$WORK/src" || return 1
    cd "$WORK/src" || return 1
    git config user.email test@example.invalid && git config user.name test
    # this checkout's ci.sh and VERSION, committed or not
    cp "$ROOT/tools/ci.sh" tools/ci.sh && cp "$ROOT/VERSION" VERSION
    git commit -q -a --allow-empty -m "the checkout's ci.sh"
}

teardown() { cd / && rm -rf "$WORK"; }

@test "dist refuses a tag that does not match VERSION, before writing anything" {
    git tag -a v0.0.1 -m test
    run tools/ci.sh dist
    [ "$status" -ne 0 ] && [[ $output == *"tag v0.0.1 does not match VERSION ($(tr -d ' \n' < VERSION))"* ]] \
        || { echo "status $status: $output"; return 1; }
    [ ! -e build-dist ] && [ -f dist/glava.service.in ] || { ls -R build-dist dist; return 1; }
}

@test "the tarball is the same for a commit each time, so its checksum can be published" {
    local v a b
    v=$(tr -d ' \n' < VERSION)
    a=$(git archive --format=tar --prefix="glava-$v/" HEAD | gzip -n -9 | sha256sum)
    sleep 1
    b=$(git archive --format=tar --prefix="glava-$v/" HEAD | gzip -n -9 | sha256sum)
    [ "$a" = "$b" ]
    # the recipe dist uses is this one
    grep -qF 'git archive --format=tar --prefix="$name/" HEAD | gzip -n -9' tools/ci.sh
}
