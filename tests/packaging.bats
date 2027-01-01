#!/usr/bin/env bats
# packaging/arch/glava-njhoffman (the Arch PKGBUILD and its .SRCINFO) and tools/pkgbuild.sh, which moves it to a release

# shellcheck disable=SC2154 # pkgver, pkgrel, source, optdepends and sha256sums come from the PKGBUILD a test sources
load helpers

setup()    { glava_setup; }
teardown() { glava_teardown; }

ROOT=${SRCDIR:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)}
PKG=$ROOT/packaging/arch/glava-njhoffman

# A copy of the package files, and a release v9.8.7 whose .sha256 asset is a file:// URL
pkg_sandbox() {
    command -v curl >/dev/null || skip "tools/pkgbuild.sh needs curl"
    mkdir -p "$SANDBOX/pkg" "$SANDBOX/rel/v9.8.7"
    cp "$PKG/PKGBUILD" "$PKG/.SRCINFO" "$SANDBOX/pkg/"
    printf '%s  glava-9.8.7.tar.gz\n' "$(printf 'a%.0s' {1..64})" > "$SANDBOX/rel/v9.8.7/glava-9.8.7.tar.gz.sha256"
    export PKGBUILD_DIR=$SANDBOX/pkg GLAVA_RELEASES=file://$SANDBOX/rel
}

# FIELD of .SRCINFO (its first value)
srcinfo() { sed -n "s/^\t$1 = //p" "$2" | head -n 1; }

@test "the PKGBUILD and its .SRCINFO name the same version, tarball and checksum" {
    # shellcheck disable=SC1091
    source "$PKG/PKGBUILD"
    [ "$(srcinfo pkgver "$PKG/.SRCINFO")" = "$pkgver" ]
    [ "$(srcinfo pkgrel "$PKG/.SRCINFO")" = "$pkgrel" ]
    [ "$(srcinfo source "$PKG/.SRCINFO")" = "${source[0]}" ]
    [ "$(srcinfo sha256sums "$PKG/.SRCINFO")" = "${sha256sums[0]}" ]
    [[ ${source[0]} == "https://github.com/njhoffman/glava/releases/download/v$pkgver/glava-$pkgver.tar.gz" ]]
    local d
    for d in "${optdepends[@]}"; do
        grep -qxF "$(printf '\toptdepends = %s' "$d")" "$PKG/.SRCINFO" || { echo ".SRCINFO lacks $d"; return 1; }
    done
    [ "$(grep -c '^.optdepends = ' "$PKG/.SRCINFO")" = "${#optdepends[@]}" ]
    # the suspected packaging traps: arch-meson's --auto-features=enabled requiring libobs, meson's strip
    # leaving makepkg's -debug package empty
    grep -q -- '-Dobs=disabled' "$PKG/PKGBUILD"
    grep -q -- '-Dstrip=false' "$PKG/PKGBUILD"
}

@test "tools/pkgbuild.sh moves both files to a release, with its checksum, back to pkgrel 1" {
    pkg_sandbox
    sed -i 's/^pkgrel=.*/pkgrel=3/' "$SANDBOX/pkg/PKGBUILD"
    run "$ROOT/tools/pkgbuild.sh" 9.8.7
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    local sum
    sum=$(printf 'a%.0s' {1..64})
    grep -qx 'pkgver=9.8.7' "$SANDBOX/pkg/PKGBUILD"
    grep -qx 'pkgrel=1' "$SANDBOX/pkg/PKGBUILD"
    grep -qx "sha256sums=('$sum')" "$SANDBOX/pkg/PKGBUILD"
    [ "$(srcinfo pkgver "$SANDBOX/pkg/.SRCINFO")" = 9.8.7 ]
    [ "$(srcinfo sha256sums "$SANDBOX/pkg/.SRCINFO")" = "$sum" ]
    [ "$(srcinfo source "$SANDBOX/pkg/.SRCINFO")" = "file://$SANDBOX/rel/v9.8.7/glava-9.8.7.tar.gz" ]
}

@test "tools/pkgbuild.sh refuses a bad version or a release without its checksum, changing nothing" {
    pkg_sandbox
    run "$ROOT/tools/pkgbuild.sh" v9.8.7
    [ "$status" -eq 2 ]
    run "$ROOT/tools/pkgbuild.sh" 9.8.6
    [ "$status" -eq 1 ]
    [[ $output == *"no glava-9.8.6.tar.gz.sha256 on release v9.8.6"* ]]
    printf 'deadbeef  glava-9.8.7.tar.gz\n' > "$SANDBOX/rel/v9.8.7/glava-9.8.7.tar.gz.sha256"
    run "$ROOT/tools/pkgbuild.sh" 9.8.7
    [ "$status" -eq 1 ]
    cmp -s "$PKG/PKGBUILD" "$SANDBOX/pkg/PKGBUILD"
    cmp -s "$PKG/.SRCINFO" "$SANDBOX/pkg/.SRCINFO"
}
