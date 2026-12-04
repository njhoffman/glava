# TODO

Open work for the njhoffman/glava fork of jarcode-foss/glava (upstream master `6fc0e32`, last upstream commit 2021-06-17).
Reviewed: 2026-12-04

## 1. glava

- [ ] **Fresh build fails on current GCC.** (p1) [bug] glfft uses stdio/errno without including them
    `glfft/glfft_gl_interface.hpp` calls `vfprintf`, `fprintf`, `stdout`, `stderr` and `errno` but only includes
    `time.h`, `stdarg.h`, `stdlib.h`, `string.h`, `error.h`; older libstdc++ pulled them in transitively, GCC 13+ does not.
    `meson setup b -Ddisable_obs=true && ninja -C b` stops with "'stdout' was not declared in this scope".
    Fix: add `#include <stdio.h>` and `#include <errno.h>` to the `extern "C"` block.
- [ ] **Default meson setup fails without libobs.** (p2) [bug] `disable_obs` defaults to false
    `meson_options.txt` enables the OBS plugin by default, so a plain `meson setup build` errors with
    "C shared or static library 'obs' not found" on any machine without OBS headers. Make it a `feature` option
    (`auto`) or default `disable_obs` to true, matching how `disable_config` already defaults to true.
- [ ] **-std=c++11 passed as a C argument.** (p3) [chore] `meson.build:84` and `:98` put it in `c_args`
    Produces "command-line option '-std=c++11' is valid for C++/ObjC++ but not for C" for every C file.
    Move it to `cpp_args` (or `default_options: ['cpp_std=c++11']`).
- [ ] **Meson deprecations.** (p3) [chore] `run_command` without `check:`, `meson.source_root()`
    Meson 1.10 warns on both. Add `check: true` (or `false` where failure is expected, e.g. `git describe`
    outside a clone), replace `meson.source_root()` with `meson.project_source_root()`, and set `meson_version`.
    The `run_command('find', ...)` source globbing (`meson.build:82`, `:89`) also defeats reconfigure-on-new-file;
    list sources explicitly.
- [ ] **Unchecked read() in FIFO input.** (p3) [bug] `glava/fifo.c:81` ignores the return value
    The drain read in the `default:` branch discards errors and EOF (a closed MPD FIFO would spin).
    Check for `-1`/`0` and handle EINTR/EOF; this is also the only `-Wunused-result` warning in the build.
- [ ] **Version string for fork builds.** (p2) [chore] version comes from `git describe --tags`
    `meson.build:4` yields `v1.6.3-90-g6fc0e32` and an empty string in a tarball. Decide the fork's version
    scheme (see CHANGELOG.md) and give meson a fallback when `git describe` fails.
- [ ] **No CI.** (p2) [test] nothing builds the project on push
    Add a GitHub Actions workflow that builds with `-Ddisable_obs=true` on gcc and clang, and runs
    `glava --run-tests` under Xvfb with Mesa llvmpipe if the test mode works with software GL.
- [ ] **Replace legacy Makefile.** (p3) [refactor] the compatibility `Makefile` wipes `build/` on any state change
    It also uses bash `[[` under make's default `/bin/sh`. Either drop it or reduce it to thin meson/ninja targets.
- [ ] **CPU FFT path still in render.c.** (p3) [refactor] `glava/render.c:2176` marked for replacement by GLSL FFT
    GLFFT is already vendored; check whether the CPU path is still needed as a fallback for GL < 4.3 before removing.
- [ ] **glava-config enable handling.** (p3) [feature] `glava-config/window.lua:684` leaves the enable toggle unhandled
- [ ] **PipeWire input.** (p2) [feature] only PulseAudio and MPD FIFO inputs exist (`glava/pulse_input.c`, `glava/fifo.c`)
    Works today through pipewire-pulse; a native PipeWire input would drop the libpulse dependency on modern desktops.
- [ ] **Wayland support.** (p3) [feature] backends are X11-only (GLX, GLFW over X)
    Runs under XWayland as a normal window, but desktop/background mode needs wlr-layer-shell on wlroots compositors.

## 2. Docs

- [ ] **README points to upstream and dead image host.** (p3) [docs] `README.md` links jarcode-foss issues and wiki,
    and the WM compatibility table uses `placehold.it` status images (16 of them), which no longer resolve.
    Replace with plain text or Unicode markers; add a short fork note at the top.
- [ ] **Document build dependencies per distro.** (p3) [docs] README lists no package names
    Needed: meson, ninja, libpulse, libX11, libXext, libXrender (GLX backend), a GL implementation; optional libglfw, libobs, and lua + lgi + luafilesystem for glava-config.
