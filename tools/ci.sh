#!/usr/bin/env bash
# CI steps, shared by .github/workflows/ci.yml and local runs in a container:
#
#   tools/ci.sh deps [dist]    install build and test dependencies (apt or pacman, as root); dist: only what the
#                              tarball job builds and tests with (apt)
#   tools/ci.sh build [ASAN]   configure and build build-ci/ (standalone, debug); ASAN=asan adds AddressSanitizer
#   tools/ci.sh test           meson test (bats suites, C unit tests, render tests on Xvfb)
#   tools/ci.sh asan           tests/asan.bats against build-ci/ (built with `build asan`), then every suite
#                              (meson test) on that build, for memory errors (leaks are asan.bats's)
#   tools/ci.sh install        a release build installed to a scratch prefix: the suites that test an
#                              installed glava run against it, then it is uninstalled
#   tools/ci.sh extras-deps    what lint and the optional backends need (Arch: glfw, shellcheck, ruff)
#   tools/ci.sh lint           shellcheck, zsh -n, groff warnings, ruff (also `just lint`)
#   tools/ci.sh extras         build with the GLFW backend (-Dglfw=true)
#   tools/ci.sh dist           build-dist/glava-VERSION.tar.gz (git archive of HEAD) and its .sha256, checked to build
#                              outside any git checkout with the version VERSION names (on a tag, the tag's)
#
# CC picks the compiler (gcc or clang). Local check of the committed HEAD (a clone, not a copy: the version
# comes from the tags, and a copy would carry the host's build directories):
#   docker run --rm -v "$PWD:/src:ro" ubuntu:24.04 bash -c \
#     'apt-get update -qq && apt-get install -y -qq git ca-certificates &&
#      git config --global --add safe.directory "*" &&
#      git clone -q /src /w && cd /w && tools/ci.sh deps && tools/ci.sh build && tools/ci.sh test'
# (the image has no git; the mount belongs to another user, which git refuses without safe.directory)
set -euo pipefail

BUILD="build-ci"

# apt-get update, again after a pause when a mirror is mid-sync ("File has unexpected size"): -o
# APT::Update::Error-Mode=any makes such a failure an error instead of a warning with old indexes
apt_update() {
    local i
    for i in 1 2 3; do
        apt-get update -qq -o APT::Update::Error-Mode=any && return 0
        echo "apt-get update failed (try $i of 3)" >&2
        sleep 20
    done
    return 1
}

# apt-get install, after a pause and a fresh apt_update when it fails: a mirror mid-sync can 404 on packages the
# index names, and security.ubuntu.com has stayed so for minutes (three tries 20 s apart all failed), so the pauses
# grow: 30, 60, 120 and 240 s, about 8 minutes in all
apt_install() {
    local i pause=30
    for i in 1 2 3 4 5; do
        apt-get install -y -qq --no-install-recommends "$@" >/dev/null && return 0
        (( i < 5 )) || break
        echo "apt-get install failed (try $i of 5; again in $pause s)" >&2
        sleep "$pause"
        pause=$(( pause * 2 ))
        apt_update
    done
    return 1
}

# pacman -Syu with the same retries: a mirror mid-sync serves a database and packages that disagree (404s,
# "invalid or corrupted package"); -Syy before each new try takes fresh databases
pacman_install() {
    local i pause=30
    for i in 1 2 3 4 5; do
        pacman -Syu --noconfirm --needed "$@" >/dev/null && return 0
        (( i < 5 )) || break
        echo "pacman -Syu failed (try $i of 5; again in $pause s)" >&2
        sleep "$pause"
        pause=$(( pause * 2 ))
        pacman -Syy --noconfirm >/dev/null || true
    done
    return 1
}

deps() {
    if [[ ${1:-} == dist ]] && command -v apt-get >/dev/null; then
        # the tarball job: build from the tarball and run its man and units suites only
        export DEBIAN_FRONTEND=noninteractive
        apt_update
        apt_install \
            build-essential meson ninja-build pkg-config git ca-certificates python3 \
            libpulse-dev libx11-dev libxext-dev libxrandr-dev libxrender-dev libgl-dev \
            bats groff man-db bsdutils
        return
    fi
    if command -v apt-get >/dev/null; then
        export DEBIAN_FRONTEND=noninteractive
        apt_update
        apt_install \
            build-essential clang libblocksruntime-dev libclang-rt-dev meson ninja-build pkg-config git ca-certificates \
            libpulse-dev libx11-dev libxext-dev libxrandr-dev libxrender-dev libgl-dev \
            bats bash-completion zsh fish groff man-db bsdutils python3 \
            xvfb xauth libgl1-mesa-dri mesa-utils x11-apps x11-utils imagemagick python3-pil \
            pulseaudio pulseaudio-utils systemd desktop-file-utils curl feh \
            xdotool i3-wm fzf ffmpeg python3-gi python3-gi-cairo gir1.2-gtk-3.0
    elif command -v pacman >/dev/null; then
        pacman_install \
            base-devel clang meson ninja pkgconf git \
            libpulse libx11 libxext libxrandr libxrender mesa \
            bats bash-completion zsh fish groff man-db util-linux python \
            xorg-server-xvfb xorg-xauth mesa-utils xorg-xwd xorg-xprop xorg-xwininfo imagemagick python-pillow \
            pulseaudio systemd desktop-file-utils curl feh \
            xdotool i3-wm fzf ffmpeg python-gobject python-cairo gtk3
    else
        echo "ci.sh: no apt-get or pacman" >&2
        return 1
    fi
}

build() {
    local opts=(-Dstandalone=true --buildtype=debug)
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
    local rc=0
    export GLAVA_TEST_PROGRESS=$PWD/$BUILD/meson-logs/progress.log
    mkdir -p "${GLAVA_TEST_PROGRESS%/*}" && : > "$GLAVA_TEST_PROGRESS"
    # a skip for a missing tool fails (tests/helpers.bash): CI installs every tool the tests use
    GLAVA_TEST_TOOLS_REQUIRED=1 meson test -C "$BUILD" --print-errorlogs || rc=$?
    # meson prints no subtest skips: list them, so one that should not happen here can be seen
    echo "--- skipped subtests ---"
    grep -E '^ok [0-9]+ .* # skip' "$BUILD/meson-logs/testlog.txt" | sed -E 's/^ok [0-9]+ //' | cut -c1-200 || true
    # the bats suites speak TAP: meson prints only their stderr, while a failed test's details
    # (its "# " lines) are on stdout, in the test log
    if (( rc != 0 )); then
        echo "--- failed subtests (from $BUILD/meson-logs/testlog.txt) ---"
        grep -B60 -A25 '^not ok' "$BUILD/meson-logs/testlog.txt" | grep -E '^(not ok|# )' | cut -c1-300 || true
        # a suite meson killed at its time limit leaves nothing in testlog.txt: the tests' own record does
        echo "--- tests started without an end (a suite killed mid-test), then the last 15 lines of $GLAVA_TEST_PROGRESS ---"
        awk '$2 == "start" { open[$3 " " $4] = $0 } $2 == "end" { delete open[$3 " " $4] }
             END { for (k in open) print open[k] }' "$GLAVA_TEST_PROGRESS" | sort
        echo "..."
        tail -n 15 "$GLAVA_TEST_PROGRESS"
    fi
    return $rc
}

asan() {
    # glava needs a display to pick its window backend, even though these tests open no window
    if [[ -z ${DISPLAY:-} ]]; then
        GLAVA_ASAN=$PWD/$BUILD/glava xvfb-run -a bats tests/asan.bats
    else
        GLAVA_ASAN=$PWD/$BUILD/glava bats tests/asan.bats
    fi
    # Every suite on the ASan build. Leaks are off: many tests end glava early or on an error path, where
    # what is still allocated at exit is expected. A memory error exits 86, which no test expects from glava.
    # Nested-function trampolines need detect_stack_use_after_return=0 (see asan.bats).
    ASAN_OPTIONS=detect_leaks=0:detect_stack_use_after_return=0:exitcode=86 test_
}

install_() {
    local build=build-install prefix=$PWD/ci-prefix
    git config --global --add safe.directory "$PWD"
    rm -rf "$build" "$prefix"
    # every install directory follows --prefix: nothing may land outside it
    meson setup "$build" --prefix="$prefix" --buildtype=release -Dwerror=true
    ninja -C "$build"
    meson install -C "$build" --quiet
    local outside
    outside=$(meson introspect "$build" --installed | python3 -c \
        'import json, sys; print("\n".join(d for d in json.load(sys.stdin).values() if not d.startswith(sys.argv[1] + "/")))' "$prefix")
    [[ -z $outside ]] || { echo "installed outside $prefix:"; echo "$outside"; return 1; }
    # the installed manual's FILES section names this prefix's shader directory
    grep -q "^\.I $prefix/etc/xdg/glava/\$" "$prefix/share/man/man1/glava.1" \
        || { echo "the installed glava.1 does not name $prefix/etc/xdg/glava/"; return 1; }
    # the pixel-test module is for debug builds' --run-tests only
    [[ ! -e $prefix/etc/xdg/glava/test && ! -e $prefix/etc/xdg/glava/test_rc.glsl ]] \
        || { echo "a release install has the test module"; return 1; }
    # libglava.so is private: in libdir/glava, with no header and nothing in the loader's search path
    local public
    public=$(meson introspect "$build" --installed | python3 -c \
        'import json, re, sys; print("\n".join(d for d in json.load(sys.stdin).values() if re.search(r"/include/|/lib[^/]*(/[^/]*-linux-gnu)?/libglava", d)))')
    [[ -z $public ]] || { echo "installed publicly:"; echo "$public"; return 1; }
    compgen -G "$prefix/lib*/glava/libglava.so" >/dev/null || compgen -G "$prefix/lib/*/glava/libglava.so" >/dev/null \
        || { echo "no libglava.so in libdir/glava"; return 1; }
    # it finds its libglava.so (RUNPATH) and its shaders without help
    local bin=$prefix/bin/glava
    env -u LD_LIBRARY_PATH "$bin" --version
    local suite failed=0
    for suite in cli help completion man; do
        GLAVA=$bin SRCDIR=$PWD bats "tests/$suite.bats" || failed=1
    done
    # the gallery finds this install's presets, shaders and glava, and is documented and completed
    local gallery=$prefix/bin/glava-gallery
    grep -q $'^bars\t' < <("$gallery" --list) || { echo "glava-gallery lists no presets"; failed=1; }
    grep -q -- '- #request mod bars' < <(NO_COLOR=1 "$gallery" --preview wave) || { echo "glava-gallery finds no shaders"; failed=1; }
    # an installed gallery names its clips as the checkout's does
    [[ $(python3 -B -c 'import sys; sys.path.insert(0, sys.argv[1]); import gallery_web; print(gallery_web.renderer())' \
        "$prefix/share/glava/gallery") == "$(python3 -B -c 'import sys; sys.path.insert(0, "examples"); import gallery_web; print(gallery_web.renderer())')" ]] \
        || { echo "renderer.sha256 is not of the files in gallery_web.py's RENDERER"; failed=1; }
    [[ -f $prefix/share/man/man1/glava-gallery.1 && -f $prefix/share/zsh/site-functions/_glava-gallery \
        && -f $prefix/share/bash-completion/completions/glava-gallery ]] || { echo "glava-gallery's man page or completions are missing"; failed=1; }
    ninja -C "$build" uninstall >/dev/null
    local left
    left=$( [[ ! -d $prefix ]] || find "$prefix" -type f) # uninstall removes the emptied prefix
    [[ -z $left ]] || { echo "left after uninstall:"; echo "$left"; return 1; }
    return $failed
}

extras_deps() {
    if command -v pacman >/dev/null; then
        pacman_install glfw shellcheck ruff
    else
        echo "ci.sh extras-deps: Arch only (ruff comes from its repositories)" >&2
        return 1
    fi
}

lint() {
    shellcheck -x -s bash completions/glava.bash tests/bash_complete.bash tests/helpers.bash tests/shoot.bash tests/bin/xvfb-run tools/ci.sh tools/pkgbuild.sh examples/*.sh
    # assertions bats does not see fail: `! cmd` alone, and the first half of `[ a ] && [ b ]` alone
    # no -s bats: shellcheck 0.12 knows bats files only by their #! line
    shellcheck -i SC2314,SC2315 tests/*.bats
    if grep -nE '^ +\[.*\]\]? && \[' tests/*.bats | grep -vE '\|\||\\$'; then
        echo "one assertion a line: a false first half of && does not fail a test" >&2
        return 1
    fi
    zsh -n completions/_glava
    zsh -n tests/zsh_complete.zsh
    groff -man -ww -z docs/glava.1
    ruff check --line-length 120 bench/glava_bench.py tools/embed_completions.py tests/fake_wm.py tests/pipe_fuzz.py
    ruff check --isolated --select E4,E7,E9,F examples/*.py # errors, whatever style rules this machine has
}

extras() {
    local build=build-extras
    git config --global --add safe.directory "$PWD"
    rm -rf "$build"
    meson setup "$build" -Dstandalone=true -Dglfw=true --buildtype=debug
    ninja -C "$build"
    grep -q '^glfw' < <("$build"/glava --list=backends) || { echo "no glfw backend:"; "$build"/glava --list=backends; return 1; }
    # it draws on Xvfb for a few seconds without a GLFW error (setswap ran before the context existed until 1.18.1)
    local fifo=$PWD/$build/audio.fifo err=$PWD/$build/glfw.err status=0
    [[ -p $fifo ]] || mkfifo "$fifo"
    (cd glava && GLAVA_WM_WAIT=0 timeout 5 xvfb-run -a "../$build/glava" -b glfw -a fifo -r "setsource $fifo" \
        -r 'setgeometry 0 0 200 150' >/dev/null 2>"$err") || status=$?
    if (( status != 124 )) || grep -q 'GLFW error' "$err"; then
        echo "the GLFW backend (exit $status, 124 expected from timeout):"; cat "$err"; return 1
    fi
}

# The release tarball: what a tag's GitHub release attaches (ci.yml's release job). It is the same each time for a
# commit (git archive's mtimes are the commit's, gzip -n stores no name or time), so its checksum can be published.
dist() {
    local v name tag tmp out=build-dist
    v=$(tr -d ' \n' < VERSION)
    name=glava-$v
    if tag=$(git describe --tags --exact-match 2>/dev/null) && [[ $tag != "v$v" ]]; then
        echo "tag $tag does not match VERSION ($v)"; return 1
    fi
    rm -rf "$out"
    mkdir -p "$out"
    git archive --format=tar --prefix="$name/" HEAD | gzip -n -9 > "$out/$name.tar.gz"
    (cd "$out" && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256")
    # it builds from the tarball alone, with no git around it (version.sh falls back to VERSION), and says so
    tmp=$(mktemp -d)
    tar -xzf "$out/$name.tar.gz" -C "$tmp"
    (cd "$tmp/$name" && ! git rev-parse --git-dir >/dev/null 2>&1) || { echo "$tmp is inside a git checkout"; return 1; }
    meson setup "$tmp/build" "$tmp/$name" >/dev/null
    ninja -C "$tmp/build" >/dev/null
    local got
    got=$("$tmp/build/glava" --version)
    [[ $got == "GLava (glava) v$v "* ]] || { echo "the tarball's glava says: $got (expected v$v)"; return 1; }
    meson test -C "$tmp/build" --print-errorlogs man units
    rm -rf "$tmp"
    ls -l "$out"
    cat "$out/$name.tar.gz.sha256"
}

case ${1:-} in
    deps)  deps "${2:-}" ;;
    build) build "${2:-}" ;;
    test)  test_ ;;
    asan)  asan ;;
    install) install_ ;;
    extras-deps) extras_deps ;;
    lint)  lint ;;
    extras) extras ;;
    dist)  dist ;;
    *)     sed -n '2,/^set -euo/{/^set -euo/d;p}' "$0"; exit 2 ;;
esac
