#!/usr/bin/env bash
# tools/pkgbuild.sh VERSION: point packaging/arch/glava-njhoffman (PKGBUILD and .SRCINFO) at the published release
# vVERSION, with the checksum from its glava-VERSION.tar.gz.sha256 asset (pkgrel back to 1). Publishing to the AUR is
# left to the maintainer: copy both files into the AUR repository and push there.
# PKGBUILD_DIR and GLAVA_RELEASES (the download URL prefix) change where it works, for the tests.
set -euo pipefail

version=${1:-}
if [[ ! $version =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "usage: tools/pkgbuild.sh VERSION (X.Y.Z, a published release)" >&2
    exit 2
fi
dir=${PKGBUILD_DIR:-$(dirname "$0")/../packaging/arch/glava-njhoffman}
releases=${GLAVA_RELEASES:-https://github.com/njhoffman/glava/releases/download}
tarball=glava-$version.tar.gz

sums=$(curl -fsSL "$releases/v$version/$tarball.sha256") || {
    echo "pkgbuild: no $tarball.sha256 on release v$version (is it published, and its release job done?)" >&2
    exit 1
}
sum=$(awk -v f="$tarball" '$2 == f { print $1 }' <<< "$sums")
if [[ ! $sum =~ ^[0-9a-f]{64}$ ]]; then
    echo "pkgbuild: no checksum for $tarball in its .sha256 asset" >&2
    exit 1
fi

sed -i -e "s/^pkgver=.*/pkgver=$version/" -e "s/^pkgrel=.*/pkgrel=1/" \
    -e "s/^sha256sums=.*/sha256sums=('$sum')/" "$dir/PKGBUILD"
sed -i -e "s/^\tpkgver = .*/\tpkgver = $version/" -e "s/^\tpkgrel = .*/\tpkgrel = 1/" \
    -e "s|^\tsource = .*|\tsource = $releases/v$version/$tarball|" \
    -e "s/^\tsha256sums = .*/\tsha256sums = $sum/" "$dir/.SRCINFO"
echo "glava-njhoffman $version-1 ($sum)"
