# CLAUDE.md

GLava: an OpenGL audio spectrum visualizer for X11 (C).
This checkout is a personal fork.

## Remotes

- `origin`: `git@github.com:njhoffman/glava.git` (the fork; `master` tracks `origin/master`)
- `upstream`: `git@github.com:jarcode-foss/glava` (the original project; its `vX.Y.Z` tags are upstream's, never push them to `origin`)
- `glad/` is a git submodule (https://github.com/Dav1dde/glad), used only by `glad_generate.sh` when building with `-Dglad=true`.

Sync with upstream: `git fetch upstream && git merge upstream/master`.

## Layout

- `glava/`: the core library (`libglava.so`)
  - `glava.c`: argument parsing, entry point, test mode (`--run-tests`)
  - `render.c`: renderer, shader pipeline, audio-to-texture upload, FFT (the largest file)
  - `glsl_ext.c`: GLSL preprocessor extensions (`#request`, `#include`, `#define` handling for shader config)
  - `glx_wcb.c`, `glfw_wcb.c`, `xwin.c`: window creation backends (GLX default, GLFW legacy) and X11 helpers
  - `pulse_input.c`, `fifo.c`: audio input (PulseAudio, MPD FIFO)
  - `glad.c`/`glad.h`/`khrplatform.h`: generated GL loader (do not hand-edit; regenerate via `glad_generate.sh`)
- `glava-cli/cli.c`: the `glava` executable, a thin wrapper around `libglava`
- `examples/gallery*`: the preset gallery and its web page (`gallery_web.py`, `.html`), installed as `glava-gallery` (`dist/glava-gallery.in` runs the scripts from
  `datadir/glava/gallery`); its help, man page and completions come from the one spec in `gallery_help.sh`
  Its clips are named for what draws them: a new source file that changes the picture goes into `RENDERER` in `gallery_web.py`
  and the same list in `meson.build`; a change to how clips are recorded bumps `FORMAT`
- `examples/`: driver scripts for `--pipe` and presets (tested by `tests/examples.bats` with fake mpc/pactl/pkill)
- `dist/`: templates for the systemd user unit and the XDG autostart entry (meson fills in the binary's path)
- `shaders/glava/`: GLSL modules (`bars`, `circle`, `graph`, `radial`, `wave`), `rc.glsl` (main config), `env_*.glsl` (per-WM defaults), `test/` and `test_rc.glsl` (test mode)

## Build

Meson + Ninja. The version comes from `tools/version.sh`: `git describe --tags` in a git checkout with tags,
otherwise `v` + `VERSION` (tarballs, shallow clones). A release bumps `VERSION`, the CHANGELOG and `docs/glava.1`'s `.TH`
together (`tests/man.bats` checks all three agree).
Options (`meson_options.txt`, renamed in 1.12.0 after upstream PR #202): `glx` (default true), `glfw`,
`standalone` (`obs` is ignored: the OBS plugin was removed in 1.53.0). Dependencies come from pkg-config. Build directories configured with the old
names (`disable_obs`, ...) cannot regenerate; the Justfile's recipes delete them first (`migrate-builddirs`).

```sh
meson setup build                            # add -Dstandalone=true to run from the build dir without installing
ninja -C build
./build/glava -h                              # standalone builds only find shaders in-tree
```

Builds cleanly with GCC 15 since v1.7.0, with no warnings since 1.16.0: GCC 14+ builds use `-ftrampoline-impl=heap`, so
the nested functions no longer need an executable stack (older GCC still warns). Clang builds too (it needs `libblocksruntime-dev`).

The top-level `Makefile` is a thin compatibility wrapper (its own `build-make/`, `tests/make.bats`); prefer meson directly.
`build/` is git-ignored; use a separate directory (e.g. `build-debug` with `--buildtype=debug`, which defines `GLAVA_DEBUG`) for experiments.

## Justfile

`just build` (standalone debug build in `build-dev/`), `just test`, `just lint`, `just run ARGS`, `just install`
(release build in `build/`, installs to `~/.local`: binary, shaders in `~/.local/etc/xdg`, man page, completions).
`just release` does the same install, then symlinks `~/.local/bin/glava` and `~/.local/lib/x86_64-linux-gnu/glava/libglava.so`
to `build/`: the user's glava runs from this checkout, so `ninja -C build` updates it (shaders still need `just release`).
`build/glava`'s RUNPATH starts with `$ORIGIN`, so the linked binary loads `build/libglava.so`.
libglava is private since 1.19.0: it installs into `libdir/glava` (found through RUNPATH, for every prefix), with no header.
Do not reconfigure `build/` for experiments; it holds the `~/.local` install configuration.
Other hosts install the fork with provision's recipe (`recipe install glava`, `~/git/provision/recipes/glava.sh`): it builds
the newest release tag on GitHub (`GLAVA_REF=master` for the branch) in ghq's `njhoffman/glava` clone, so a release reaches
hosts only once its tag is pushed. Running it here replaces the `just release` links with an ordinary install.

## CLI pieces

- `glava/cli_info.c`: help text, `--list=KIND`, `--completion=SHELL`. Its `cli_requests[]` must match the
  `handlers[]` table in `render.c`, and `cli_options[]` the getopt table in `glava.c` (tests fail otherwise).
  The help follows help-format v1 (`~/.claude/CLAUDE.md`): `--help`, the commands' pages (`cli_commands[]`:
  `help`, `completion`) and `glava help TOPIC` for modules, requests, values (`cli_values[]`: every request's
  fixed values need a row), module settings and entry files. The zsh and fish switch descriptions are copies of
  `cli_options[]`'s; `tests/help.bats` checks the layout, the summaries and that the scripts agree.
- `glava/status.c`: `--status-fd` events (JSON lines). New user-visible errors go through `status_config_error`
  or `status_error` so callers get them too; `tests/status_test.c` covers the line format.
- `completions/`: the zsh/bash/fish scripts; `tools/embed_completions.py` compiles them into the binary.
- `docs/glava.1`: man page; its `.TH` version must match the newest CHANGELOG release (tested).

## Testing

`just test` (or `meson test -C build-dev`) runs the bats suites in `tests/`: `cli.bats`, `help.bats`, `completion.bats` (bash via
`tests/bash_complete.bash`, zsh in a zpty via `tests/zsh_complete.zsh`, no history written; fish via `complete -C`,
skipped where fish is not installed, as on the dev machine, but run in CI), `man.bats`.
Each test runs in a sandbox with its own shader paths, so they never touch `~/.config/glava`.
`just test-asan` builds `build-asan/` (AddressSanitizer) and runs `tests/asan.bats`, which drives shader and request
processing without a window. Run it after changes to `glsl_ext.c` or the request code in `render.c`. ASan needs
`detect_stack_use_after_return=0`: the request handlers are GCC nested functions, called through trampolines.
C unit tests (`tests/*_test.c`, built next to glava, run by `meson test` and `tests/units.bats`): `fifo_test` drives the
FIFO audio backend against a real FIFO, `glsl_version_test` the shader `#version` scanner, `glsl_ext_test` the preprocessor
(`--fuzz COUNT SEED`; `asan.bats` runs that too), `glsl_words_test` the unknown-word check; none needs a window.
`tests/render.bats` renders on its own Xvfb display (llvmpipe, `GLAVA_WM_WAIT=0` since Xvfb has no window manager)
whenever `xvfb-run` is installed, so `just test` covers window creation and shader compilation without opening windows;
`GLAVA_TEST_RENDER=1` runs it on the real display (the GPU driver) instead, and enables the bench render test.
Under Xvfb, `cd glava && GLAVA_WM_WAIT=0 xvfb-run -a ../build-dev/glava` reproduces display-related reports headless
(`-s '-screen 0 640x480x24 -extension RENDER'` for a server without alpha visuals).

GLava's own pixel test, compiled in only for debug builds, renders `shaders/glava/test` with `test_rc.glsl` into an
offscreen framebuffer and checks pixels: `cd glava && ../build-dev/glava --run-tests` (standalone looks for shaders at
`../shaders/glava` relative to the cwd). `tests/render.bats` runs it (Xvfb, or the GPU with `GLAVA_TEST_RENDER=1`), so
`just test` and CI cover it.
A compile with zero new warnings is the baseline check for C changes.

## CI

`.github/workflows/ci.yml` runs `tools/ci.sh deps|build|test|asan` in containers (ubuntu:24.04 gcc/clang/ASan, archlinux gcc).
Reproduce a job locally: `docker run --rm -v "$PWD:/src:ro" ubuntu:24.04 bash -c 'apt-get update -qq && apt-get install -y -qq git ca-certificates && git config --global --add safe.directory "*" && git clone -q /src /w && cd /w && tools/ci.sh deps && tools/ci.sh build && tools/ci.sh test'`
(`-e CC=clang` for the clang jobs; clone, not copy: the build needs the tags. The image has no git, and the
mount belongs to another user, which git refuses without `safe.directory`). Not while `just test` runs: the load
fails its timing-sensitive pixel tests. New build or test dependencies go into `tools/ci.sh deps` for both distros.
The `dist` job builds the source tarball (`tools/ci.sh dist`, `just dist`: `build-dist/glava-X.Y.Z.tar.gz` and its
`.sha256`, built outside git, `--version` checked) on every push; on a `vX.Y.Z` tag, once every job passes, the `release`
job attaches both to the GitHub release (creating it from the CHANGELOG section if it is missing). `dist/` is the
session templates, not output.
The release job also attaches a `PKGBUILD` for the release (`tools/pkgbuild.sh` needs the published checksum, so it cannot
run before the push). The copy in `packaging/arch/` moves with `just pkgbuild X.Y.Z` after a push, once the newest
release's job is done; commit it with the next change.

## Benchmarks

`just bench` (release standalone build in `build-bench/`; opens a window per run, keep it visible),
`just bench-compare` (exit 1 on regression vs `bench/baselines/<machine>.json`), `just bench-history`.
Results are per machine (GPU + CPU key) in `bench/results/<machine>.jsonl`; commit new results with the change
they measure. Run `just bench-compare` after changes to `render.c`, `glava.c`, shaders or audio input, and
re-baseline (`just bench-baseline --label ...`) only on purpose (driver change, accepted trade-off).
Details: `bench/README.md`.

## Conventions

- C style is Linux kernel style with the changes in `CONTRIBUTING.md`: 4-space indentation (no tabs), opening brace always on the same line, `case` labels indented, preprocessor directives indented with the code, aligned repetitive lines.
- Backend-specific code is guarded by `GLAVA_GLX`, `GLAVA_GLFW`, `GLAVA_UNIX`, `GLAVA_STANDALONE` defines set in `meson.build`.
- Shader option names in `shaders/glava/*.glsl` are user-facing config: renaming one breaks existing user configs in `~/.config/glava`.
- Keep changes upstreamable where practical (one concern per commit).

## Project files

- `TODO.md`: open work for this fork (todo-status format).
- `CHANGELOG.md`: fork changes since upstream `v1.6.3-90-g6fc0e32`.
