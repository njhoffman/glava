#!/usr/bin/env bash
# CI steps, shared by .github/workflows/ci.yml and local runs in a container:
#
#   tools/ci.sh deps           install build and test dependencies (apt or pacman, as root)
#   tools/ci.sh build [ASAN]   configure and build build-ci/ (standalone, debug); ASAN=asan adds AddressSanitizer
#   tools/ci.sh test           meson test (bats suites, C unit tests, render tests on Xvfb)
#   tools/ci.sh asan           tests/asan.bats against build-ci/ (built with `build asan`)
#
# CC picks the compiler (gcc or clang). Local check of a fresh checkout:
#   docker run --rm -v "$PWD:/src:ro" ubuntu:24.04 bash -c \
#     'cp -a /src /w && cd /w && tools/ci.sh deps && tools/ci.sh build && tools/ci.sh test'
set -euo pipefail

BUILD=build-ci

deps() {
    if command -v apt-get >/dev/null; then
        export DEBIAN_FRONTEND=noninteractive
        apt-get update -qq
        apt-get install -y -qq --no-install-recommends \
            build-essential clang libblocksruntime-dev meson ninja-build pkg-config git ca-certificates \
            libpulse-dev libx11-dev libxext-dev libxrender-dev libgl-dev \
            bats bash-completion zsh fish groff man-db bsdutils python3 \
            xvfb xauth libgl1-mesa-dri mesa-utils x11-apps imagemagick python3-pil >/dev/null
    elif command -v pacman >/dev/null; then
        pacman -Syu --noconfirm --needed \
            base-devel clang meson ninja pkgconf git \
            libpulse libx11 libxext libxrender mesa \
            bats bash-completion zsh fish groff man-db util-linux python \
            xorg-server-xvfb xorg-xauth mesa-utils xorg-xwd imagemagick python-pillow >/dev/null
    else
        echo "ci.sh: no apt-get or pacman" >&2
        return 1
    fi
}

build() {
    local opts=(-Dstandalone=true -Dobs=disabled --buildtype=debug)
    [[ ${1:-} == asan ]] && opts+=(-Db_sanitize=address -Db_lundef=false)
    # Containers check the source out as another user than the one building
    git config --global --add safe.directory "$PWD"
    echo "version: $(git describe --tags --always 2>/dev/null || echo none), CC=${CC:-cc} ($(${CC:-cc} --version | head -1))"
    rm -rf "$BUILD"
    meson setup "$BUILD" "${opts[@]}"
    ninja -C "$BUILD"
    "$BUILD"/glava --version
}

test_() {
    meson test -C "$BUILD" --print-errorlogs
}

asan() {
    # glava needs a display to pick its window backend, even though these tests open no window
    if [[ -z ${DISPLAY:-} ]]; then
        GLAVA_ASAN=$PWD/$BUILD/glava xvfb-run -a bats tests/asan.bats
    else
        GLAVA_ASAN=$PWD/$BUILD/glava bats tests/asan.bats
    fi
}

case ${1:-} in
    deps)  deps ;;
    build) build "${2:-}" ;;
    test)  test_ ;;
    asan)  asan ;;
    *)     sed -n '2,12p' "$0"; exit 2 ;;
esac
