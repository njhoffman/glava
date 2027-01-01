# Four build directories:
#   build-dev/    standalone debug build for running from the checkout and for tests
#   build-bench/  standalone release build that the benchmark measures
#   build/        release build that `just install` installs into ~/.local
#   build-asan/   standalone debug build with AddressSanitizer for `just test-asan`
set positional-arguments := true

dev := "build-dev"
bench := "build-bench"
rel := "build"
asan := "build-asan"

default:
    @just --list

# delete build directories configured with the option names before 1.12.0 (disable_obs, ...): meson cannot
# regenerate them, and `meson setup --wipe` would reuse the old options
[private]
migrate-builddirs:
    #!/usr/bin/env bash
    for d in {{ dev }} {{ bench }} {{ rel }} {{ asan }}; do
        if grep -qs '"name": "disable_obs"' "$d/meson-info/intro-buildoptions.json"; then
            echo "removing $d (configured with pre-1.12 option names)"
            rm -rf "$d"
        fi
    done

# configure build-dev (standalone, debug: adds --run-tests) if it is not configured yet
setup: migrate-builddirs
    @test -f {{ dev }}/build.ninja || meson setup {{ dev }} -Dstandalone=true --buildtype=debug

# compile build-dev
build: setup
    ninja -C {{ dev }}

# run the bats suites (CLI, completions, man page) through test-progress when it is installed, else bats alone
test *ARGS: build
    #!/usr/bin/env sh
    export GLAVA="$(pwd -P)/{{ dev }}/glava" SRCDIR="$(pwd -P)"
    if command -v test-progress >/dev/null 2>&1; then
        exec test-progress run -- bats "$@" tests/
    fi
    exec bats "$@" tests/

# run tests/asan.bats (memory errors in shader and request processing) against an AddressSanitizer build
test-asan: migrate-builddirs
    @test -f {{ asan }}/build.ninja || meson setup {{ asan }} -Dstandalone=true --buildtype=debug -Db_sanitize=address -Db_lundef=false
    ninja -C {{ asan }}
    GLAVA_ASAN="$(pwd -P)/{{ asan }}/glava" bats tests/asan.bats

# benchmark every module (opens a window per run; keep it visible) and append to bench/results/
bench *ARGS: bench-build
    python3 bench/glava_bench.py run --glava {{ bench }}/glava "$@"

# benchmark and store the result as this machine's baseline
bench-baseline *ARGS: bench-build
    python3 bench/glava_bench.py run --glava {{ bench }}/glava --baseline "$@"

# newest benchmark result vs this machine's baseline (exit 1 on a regression)
bench-compare:
    python3 bench/glava_bench.py compare --check

# one metric over the recorded benchmark runs: `just bench-history bars --metric frame_ms.p99`
bench-history *ARGS:
    python3 bench/glava_bench.py history "$@"

# configure and compile build-bench (standalone, release)
bench-build: migrate-builddirs
    @test -f {{ bench }}/build.ninja || meson setup {{ bench }} -Dstandalone=true --buildtype=release
    ninja -C {{ bench }}

# shellcheck the bash scripts, check the zsh script parses, and lint the man page
lint:
    tools/ci.sh lint

# the release tarball of HEAD and its checksum in build-dist/, checked to build outside git
dist:
    tools/ci.sh dist

# point the Arch package (packaging/arch/glava-njhoffman) at a published release: `just pkgbuild 1.27.0`
pkgbuild VERSION:
    tools/pkgbuild.sh "$1"

# run glava from the checkout (standalone builds find shaders through ../shaders/glava)
run *ARGS: build
    cd glava && ../{{ dev }}/glava "$@"

# browse the example presets (presets/) with fzf, each run in its own window by the checkout's glava
gallery: build
    cd glava && GLAVA=../{{ dev }}/glava ../examples/gallery.sh

# The gallery in the browser
gallery-web *ARGS: build
    cd glava && GLAVA=../{{ dev }}/glava ../examples/gallery.sh web --open {{ ARGS }}

# record the gallery's missing clips, every preset in every style, for gallery-web and the installed glava-gallery alike
gallery-clips: build
    cd glava && GLAVA=../{{ dev }}/glava ../examples/gallery.sh web --record --all

# the presets one after another, 20 seconds each, with keys in the window (? lists them)
demo *PRESET: build
    cd glava && GLAVA=../{{ dev }}/glava ../examples/gallery.sh --demo {{ PRESET }}

# GLava's built-in pixel test (debug builds; tests/render.bats runs it too)
render-test: build
    cd glava && ../{{ dev }}/glava --run-tests

# render the man page
man:
    man -l docs/glava.1

# print glava's help as the user sees it
help: build
    cd glava && ../{{ dev }}/glava --help

# configure build/ for ~/.local (the options are applied every time)
[private]
rel-setup: migrate-builddirs
    #!/usr/bin/env bash
    set -euo pipefail
    prefix="$HOME/.local"
    opts=(--prefix "$prefix" --buildtype=release
          -Dshader_install_dir="$prefix/etc/xdg" -Dresource_install_dir="$prefix/share/glava")
    if [[ -f {{ rel }}/build.ninja ]]; then
        meson setup --reconfigure {{ rel }} "${opts[@]}" >/dev/null
    else
        meson setup {{ rel }} "${opts[@]}"
    fi

# build and install into ~/.local (binary, library, shaders in ~/.local/etc/xdg, man page, completions)
install: rel-setup
    ninja -C {{ rel }}
    meson install -C {{ rel }} --skip-subprojects

# The binary and library are links, so a later `ninja -C build` takes effect without reinstalling;
# shader, man page and completion changes still need this recipe.
# release build in build/, installed into ~/.local, ~/.local/bin/glava and lib/<triplet>/glava/libglava.so linked to build/
release: rel-setup
    #!/usr/bin/env bash
    set -euo pipefail
    prefix="$HOME/.local"
    root=$(pwd -P)
    ninja -C {{ rel }}
    libdir="$prefix/$(meson introspect {{ rel }} --buildoptions | python3 -c \
        'import json,sys; print(next(o["value"] for o in json.load(sys.stdin) if o["name"] == "libdir"))')"
    # drop the links first so meson install writes real files instead of through them; libdir/libglava.so and
    # include/glava.h are what releases before 1.19.0 installed (the library is private, in libdir/glava, since)
    rm -f "$prefix/bin/glava" "$libdir/glava/libglava.so" "$libdir/libglava.so" "$prefix/include/glava.h"
    meson install -C {{ rel }} --skip-subprojects --quiet
    ln -sfn "$root/{{ rel }}/glava" "$prefix/bin/glava"
    ln -sfn "$root/{{ rel }}/libglava.so" "$libdir/glava/libglava.so"
    echo "$prefix/bin/glava -> $(readlink "$prefix/bin/glava")"
    echo "$libdir/glava/libglava.so -> $(readlink "$libdir/glava/libglava.so")"
    "$prefix/bin/glava" --version

# remove what `just install` or `just release` put in ~/.local (meson's install log in build/)
uninstall:
    ninja -C {{ rel }} uninstall

# write the completion scripts from the dev build into the user's completion directories
completions: build
    #!/usr/bin/env bash
    set -euo pipefail
    data="${XDG_DATA_HOME:-$HOME/.local/share}"
    write() { mkdir -p "${2%/*}"; {{ dev }}/glava --completion="$1" > "$2"; echo "$2"; }
    write zsh "$data/zsh/site-functions/_glava"
    write bash "$data/bash-completion/completions/glava"
    fish="${XDG_CONFIG_HOME:-$HOME/.config}/fish"
    if [[ -d "$fish" ]]; then write fish "$fish/completions/glava.fish"; fi

# remove the dev and bench builds (build/ is left alone: it holds the ~/.local install configuration)
clean:
    rm -rf {{ dev }} {{ bench }} {{ asan }}
