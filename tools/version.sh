#!/bin/sh
# Prints the version meson builds into glava: `git describe --tags` when the source tree is its own git
# checkout with tags (v1.10.1, or v1.10.1-3-gabc1234 between releases), otherwise v + the VERSION file
# (release tarballs, shallow clones without tags, a source tree unpacked inside another repository).
cd "$(dirname "$0")/.." || exit 1
if [ -e .git ] && v=$(git describe --tags --match 'v[0-9]*' 2>/dev/null) && [ -n "$v" ]; then
    echo "$v"
else
    echo "v$(tr -d ' \n' < VERSION)"
fi
