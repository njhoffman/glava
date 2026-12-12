# TODO

Open work for the njhoffman/glava fork of jarcode-foss/glava (upstream master `6fc0e32`, last upstream commit 2021-06-17).
`upstream #N` refers to https://github.com/jarcode-foss/glava/issues/N (issues and PRs share the numbering).
Upstream scanned 2026-12-08: 216 issues (92 open), 45 PRs (7 open), 72 forks (nothing new upstream since 2026-08).
Reviewed: 2026-12-09

## 1. Build

- [x] **Fresh build fails on current GCC: glfft headers.** (p1) [bug] (done 2026-12-04 16:21) glfft uses stdio/errno/std::logic_error without including them
    `glfft/glfft_gl_interface.hpp` uses `vfprintf`, `fprintf`, `stdout`, `stderr`, `errno` but includes only
    `time.h`, `stdarg.h`, `stdlib.h`, `string.h`, `error.h`; `glfft/glfft_wisdom.cpp`/`glfft_common.hpp` need `<stdexcept>`, and GCC 15 also `<cstdint>`.
    Fails with "'stdout' was not declared in this scope" (upstream #162, #179, #181, #213, #228, #232, #251).
    Fix: add `<stdio.h>`, `<errno.h>` in the `extern "C"` block and `<stdexcept>` in `glfft_common.hpp`
    (same as upstream PRs #263, #185, #171 and fork Teenarp2003/glava-wayland `23ae022`).
- [x] **Link fails on GCC 10+: glava_abort defined in a header.** (p1) [bug] (done 2026-12-04 16:21) `glava/glava.h` defines, not declares, two globals
    `void (*glava_abort)(void)` and `void (*glava_return)(void)` lack `extern`, so every includer defines them and
    `-fno-common` (GCC 10 default) gives "multiple definition of glava_abort" (upstream #255, #184, #193, #223).
    Fix: add `extern` in `glava.h`, keep the definitions in `glava.c` (upstream PRs #260, #263, #185).
    Do not use the `static` variant from PR #171: it gives each file its own pointer and drops the exported
    (`visibility("default")`) hook that embedders like the OBS plugin are meant to override.
- [x] **Default meson setup fails without libobs.** (p2) [bug] (done 2026-12-04 16:27) `disable_obs` defaults to false
    A plain `meson setup build` errors with "C shared or static library 'obs' not found" (upstream #205).
    Make it a `feature` option defaulting to `auto`, or default `disable_obs` to true.
- [x] **Modernize meson.build.** (p2) [refactor] (done 2026-12-04 21:11) port upstream PR #202 (QuLogic, also merged in the GitLab fork)
    Uses `dependency('libpulse')`/`glfw3` (pkg-config, fixes FreeBSD and non-standard prefixes: upstream #170, #252),
    positive option names (`obs`, `glx`, `glfw`, `config-tool`), `cpp_std=c++11` (the stray `-std=c++11` in `c_args` is gone since 1.10.1), `include_directories` instead of `meson.source_root()`,
    and `gnu_symbol_visibility: 'hidden'`. Renaming options breaks existing build scripts; keep the old names as
    deprecated aliases or note it in the CHANGELOG. Also add `check:` to `run_command`, set `meson_version`, and replace
    the `run_command('find', ...)` source globs (`meson.build:82`, `:89`) with explicit lists.
    1.12.0: options renamed without aliases (`glx`, `glfw`, `obs` as a feature defaulting to auto, `config-tool`);
    pkg-config dependencies, optional dl/m, hidden symbol visibility (exports are the `glava.h` API), explicit
    source lists, `meson_version: '>= 0.56'`. The Justfile removes build directories with the old options; provision's
    recipe picks the option name per checkout.
- [x] **Version string for fork builds.** (p2) [chore] (done 2026-12-04 20:31) version comes from `git describe --tags`
    Decided: continue upstream numbering, first fix release is `v1.7.0`. `meson.build:4` returns an empty string
    outside a git clone (tarballs, AUR `makepkg` with shallow clones); fall back to a literal version.
    1.10.2: `tools/version.sh` falls back to `VERSION` (kept in step with the CHANGELOG by `tests/man.bats`).
- [x] **No CI.** (p2) [test] (done 2026-12-04 20:17) nothing builds the project on push
    GitHub Actions: build with `-Ddisable_obs=true` on gcc and clang (current Ubuntu and Arch containers, since
    every reported breakage is a newer-toolchain one), then `glava --run-tests` under Xvfb with Mesa llvmpipe if it works.
    1.10.1: `.github/workflows/ci.yml` runs `tools/ci.sh` in ubuntu:24.04 (gcc, clang, gcc+ASan) and archlinux (gcc)
    containers: the full meson test suite, render tests on Xvfb included (`--run-tests` too, since 1.10.3).
- [x] **Render test fails on NVIDIA.** (p2) [bug] (done 2026-12-04 20:34) `glava --run-tests` aborts with X error BadMatch in `X_GLXCreateGLXPixmap`
    Test mode (debug builds only, `-Dstandalone=true`, run from a directory whose `../shaders/glava` exists) renders to
    an offscreen GLX pixmap; the NVIDIA 580 driver (GTX 960) rejects the pixmap/FBConfig pairing. Normal windowed mode
    works on the same machine. Pick an FBConfig with `GLX_PIXMAP_BIT`, or render to an FBO in a hidden window instead.
    Blocks using the test as a regression check locally.
    Under Xvfb (llvmpipe) it fails differently: BadMatch in `X_ShmPutImage` (MIT-SHM).
    1.10.3: the pixmap was created at the screen's default depth (24) while `setopacity "native"` picks a 32-bit visual.
    Test mode already renders into an FBO, so the context is now made current on the unmapped window and no pixmap
    is created (also for the OBS hook). Passes on NVIDIA and Xvfb; `tests/render.bats` runs it.
- [x] **Executable stack in libglava.so.** (p2) [bug] (done 2026-12-04 22:47) linker warns "glava_render.c.o: requires executable stack"
    GCC nested functions in `glava/render.c` that take addresses need stack trampolines, so the library is marked
    exec-stack (some hardened kernels/SELinux policies refuse to load it). Replace those nested functions with static ones.
    Worse than a warning: glibc 2.41+ refuses to dlopen it ("cannot enable executable stack"), which breaks the OBS
    plugin. Fixed in 1.16.0 with `-ftrampoline-impl=heap` (GCC 14+) instead of rewriting the 46 handlers; GCC < 14
    keeps the old behavior. The handler table never outlives rd_new, so heap trampolines' lifetime is the same.
- [x] **Release type always says "stable".** (p3) [bug] (done 2026-12-04 18:38) `glava/glava.c:23` tests `GLAD_DEBUG` instead of `GLAVA_DEBUG`
    Debug builds print "(stable, standalone)" in `--version`. Upstream typo; one-word fix. Fixed in 1.9.2.
    (`render.c:598` also tests `GLAD_DEBUG`, correctly: that is glad's own debug-loader macro.)
- [x] **Sources found by find at configure time.** (p3) [chore] (done 2026-12-04 21:31) adding a `.c` file needs `meson setup --reconfigure`
    Hit while adding `glava/bench.c` (undefined references until reconfigure). Part of the meson modernization item.
    1.12.0: explicit source lists in `meson.build`.
- [x] **Static analysis findings.** (p2) [bug] (done 2026-12-04 19:24) upstream #149 (scan-build)
    Leaks of `buf` and `bind_header` around `glava/render.c:325-329`; `realloc` at `render.c:1254` sized with the wrong type.
    Re-run `scan-build` and `-fsanitize=address,undefined` once the build is fixed; line numbers have moved.
    Done in 1.9.4 with GCC 15 `-fanalyzer` (no scan-build here) plus ASan: a NULL window type crash (an entry without
    `setxwintype`; `tests/render.bats`), the icon loader's row stride (out of bounds for non-square icons), the pulse
    monitor name copied into a fixed 1024-byte buffer, shader header buffers leaked per compile, fd 0 never closed by
    `--copy-config`. Left: unchecked `malloc` results and `malloc(1)`/`realloc` false positives in `glava.c` argument
    parsing; rerun with `meson setup B -Dc_args=-fanalyzer` after larger changes.
- [x] **Unchecked read() in FIFO input.** (p3) [bug] (done 2026-12-04 18:43) `glava/fifo.c:81` ignores the return value
    The drain read discards errors and EOF (a closed MPD FIFO would spin). Handle `-1`/EINTR and `0`.
- [x] **Replace legacy Makefile.** (p3) [refactor] (done 2026-12-04 22:32) the compatibility `Makefile` wipes `build/` on any state change
    It uses bash `[[` under make's default `/bin/sh`. Drop it or reduce it to thin meson/ninja targets.
    1.15.0: thin wrapper in its own `build-make/`, POSIX sh, state file inside it, `--wipe` only on option changes;
    kept for old packaging scripts. `tests/make.bats` guards it.
- [ ] **Verify swap control on Mesa.** (p3) [test] (added 2026-12-04) the v1.7.1 `glXSwapIntervalMESA` fallback is untested
    Only the `GLX_EXT_swap_control` path was exercised (NVIDIA). Check `setswap 0`/`1` on an AMD or Intel Mesa machine.
    2026-12-04: Mesa 26 llvmpipe on the NVIDIA X server (`__GLX_VENDOR_LIBRARY_NAME=mesa LIBGL_ALWAYS_SOFTWARE=1`)
    lists the swap extensions per client/server but none in the usable set (`glXQueryExtensionsString`), so glava warns
    and renders unthrottled: correct. Forcing the MESA path needs an LD_PRELOAD that wraps `dlsym` (glava dlopens
    libGL), hiding GLX_EXT_swap_control from glXQueryExtensionsString; still needs a real radeonsi/iris machine.
    2026-12-08: still blocked here (the dev machine has only the GTX 960); run `setswap 0`/`1` with `setprintframes`
    on an AMD or Intel host.
- [x] **Verify OBS plugin build with libobs installed.** (p3) [test] (done 2026-12-04 22:49) only the "libobs not found" path of the v1.7.1 meson change was built
    Verified 2026-12-04 in the ubuntu:24.04 CI image with libobs-dev 30.0.2: `-Dobs=enabled` builds libglava-obs.so with
    no warnings of its own, and it dlopens. That image's GCC 13 still marks libglava.so exec-stack (glibc 2.39 allows
    it); GCC 14+ builds are RW since 1.16.0.
- [x] **Uninstall target.** (p3) [chore] (done 2026-12-04 22:21) no way to uninstall (upstream #239, PR #246 added a script)
    Document `ninja -C build uninstall` (meson provides it) instead of a custom script.
    Done: README documents it, `just uninstall` runs it for the ~/.local install; checked against a scratch prefix
    (54 files in 26 directories installed, none left).
- [x] **An installed glava outside /usr and /usr/local cannot start.** (p1) [bug] (done 2026-12-04 23:04) no runtime path to libglava.so
    The installed binary has no RUNPATH and libglava.so goes to `<prefix>/lib/x86_64-linux-gnu`, which the loader
    searches only under /usr and /usr/local: `just install` into ~/.local (or any own prefix) fails with "libglava.so:
    cannot open shared object file". `just release` hides it (a symlink into the build tree, RUNPATH `$ORIGIN`).
    Set `install_rpath` to prefix/libdir on the executable and the OBS plugin when libdir is not a system one, or link
    the CLI statically. Verified with `meson install` to a scratch prefix (`readelf -d`: no RUNPATH).
    1.16.1: install_rpath prefix/libdir on glava and the OBS plugin unless the prefix is /usr; a scratch-prefix install
    runs without LD_LIBRARY_PATH, a /usr install has no RUNPATH.
    Found by a review of the fork's changes at 2146189 (2026-12-04); line numbers are that commit's.
- [x] **Install directories ignore --prefix.** (p2) [bug] (done 2026-12-05 00:40) `meson_options.txt` defaults are absolute paths
    `shader_install_dir` '/etc/xdg', `resource_install_dir` '/usr/share/glava', `lua_install_dir` '/usr/share' and
    `obs_plugin_install_dir` '/usr/lib/obs-plugins': `--prefix=/usr/local` still writes shaders to /etc/xdg/glava and
    resources to /usr/share/glava (package manager territory), and compiles those paths in. charon's /usr/local install
    (2026-12-04) needed `-Dshader_install_dir=/usr/local/etc/xdg -Dresource_install_dir=/usr/local/share/glava` by hand.
    Default them to empty and derive from sysconfdir/xdg, datadir/glava, datadir, libdir/obs-plugins (prefix /usr keeps
    today's paths); generate the man page's paths with configure_file. Debian/Ubuntu OBS loads plugins from
    /usr/lib/x86_64-linux-gnu/obs-plugins, so that default may be wrong even for /usr (not checked).
    1.16.2: the four options default to '' and derive from prefix/sysconfdir/xdg, datadir/glava, datadir and
    libdir/obs-plugins (/usr keeps /etc/xdg and /usr/share/glava; OBS gets the multiarch libdir). The man page's paths
    still describe a /usr install (not generated).
- [x] **-Dglx=false without glfw builds a glava that cannot run.** (p3) [chore] (added 2026-12-04) (done 2026-12-05 01:04) `meson.build:63-71`
    Configure succeeds; every run (`--check` too) prints "No backend available" and exits 1. error() at configure time
    when neither backend is enabled.
    1.16.3: meson errors at configure time when neither glx nor glfw is enabled.
- [x] **The internal test module is installed for every user.** (p3) [chore] (added 2026-12-04) (done 2026-12-05 01:38) `shaders/glava/test/`, `test_rc.glsl`
    The pixel-test module (debug `--run-tests` only) lands in the system config: `--list=modules`, `--list=entries`, the
    completions, `--copy-config` and backdrop's module menus offer `test`. Install it only for debug/standalone builds.
    1.16.4: release builds' installs leave out test/ and test_rc.glsl (meson exclude); the install CI job checks it. An existing install keeps its old copy until removed.
- [x] **Packaging for the fork.** (p3) [feature] (added 2026-12-04) (done 2026-12-08 14:56) README's Installation points at Arch, AUR glava-git, NixOS and openSUSE
    packages, which build upstream 1.6.3. A PKGBUILD (AUR glava-njhoffman-git) and a tag-triggered workflow publishing a
    `meson dist` tarball. Check packager defaults: `strip=true` empties makepkg's -debug split, and `obs` as an auto
    feature becomes required under arch-meson's `--auto-features=enabled` (both suspected, not run).
    1.28.0: packaging/arch/glava-njhoffman from the release tarball (`just pkgbuild VERSION`, tests/packaging.bats);
    built and installed with makepkg in archlinux:latest: both traps were real and are avoided (-Dobs=disabled,
    -Dstrip=false; the -debug package has the symbols). Publishing to the AUR is left to the maintainer. The tarball
    workflow already existed (CI's dist and release jobs).
- [x] **libGL is loaded as libGL.so only, never libGL.so.1.** (p1) [bug] (added 2026-12-05) (done 2026-12-05 02:26) `glx_wcb.c:235`
    `dlopen(dl_names[1], ...)` ignores the loop index. The unversioned libGL.so link ships only in -dev packages on
    Debian/Ubuntu, so an install without them aborts "Failed to load GLX functions". Reproduced with a dlopen shim.
    Use `dl_names[i]` and try `libGL.so.1` first. (review 2026-12-05)
    1.16.6: dlopen(dl_names[i]); render.bats checks the first lookup with LD_DEBUG=libs.
- [x] **libglava.so installs unversioned into the public libdir.** (p3) [chore] (added 2026-12-05) (done 2026-12-05 05:37) `meson.build:122-129, 263`
    No soversion, no .pc, a generic `glava.h` in includedir: distributions flag this. Install it privately
    (libdir/glava, the RUNPATH already exists) or give it a soversion. (review 2026-12-05)
    1.19.0: private (decided 2026-12-05): libdir/glava, RUNPATH there for every prefix (the binary and the OBS plugin), no glava.h; just release links lib/<triplet>/glava/libglava.so and removes the old link; ci.sh install checks nothing lands in the public libdir or includedir; provision's recipe removes the old libdir/libglava.so.
- [x] **glava-config is built nowhere in CI and has stale code.** (p3) [chore] (added 2026-12-05) (done 2026-12-05 06:39) `meson.build`, `glava-config/`
    `run_command('find'...)` without `check:`, hard-coded `-I/usr/include/<lua>` instead of `dependency('lua-5.3')`,
    placeholder requests in `mappings.lua:9-21` (fakeident, ...), `main.lua:40-42` falls back to /home/.config/glava
    and ignores --config-dir and XDG_CONFIG_DIRS. (review 2026-12-05)
    1.21.0: dropped (decided 2026-12-05) instead of fixed: glava-config/, its four meson options (config-tool, lua_*), the Makefile's -Dconfig-tool=false, README/CONTRIBUTING/CLAUDE.md sections; the enable-handling feature item went with it.
- [x] **Small build and CI hygiene.** (p3) [chore] (added 2026-12-05) (done 2026-12-05 05:15) `.gitignore`, `tools/ci.sh:16`, `Makefile`, `ci.yml`
    .gitignore lacks build-ci/, build-install/, build-extras/, ci-prefix/ (local tools/ci.sh runs); ci.sh's header
    says `cp -a` where CLAUDE.md says clone; the Makefile hard-codes --prefix=/usr and ignores PREFIX=; ci.yml has no
    `permissions: contents: read`, no concurrency cancel, no scheduled run (archlinux:latest breakage shows only on
    push). (review 2026-12-05)

    1.18.0: .gitignore has the ci.sh directories; ci.sh's header clones; Makefile PREFIX (default /usr, part of the reconfigure state; make.bats); ci.yml read-only token, per-ref concurrency cancel, weekly Monday run.
- [x] **README and the PKGBUILD lack libXrandr.** (p2) [chore] (added 2026-12-08) (done 2026-12-08 22:33) 2026-12-08 rescan
    meson.build needs `xrandr` since 1.33.0; README.md's dependency lists (Debian and Arch) and
    packaging/arch/glava-njhoffman/PKGBUILD's `depends` omit it (tools/pkgbuild.sh only rewrites the version), so a
    build from the README fails and the package misses a runtime dependency. README's test dependencies also lack
    x11-apps, x11-utils, pulseaudio, fish and desktop-file-utils.
- [x] **Tests: flaky waits and silent skips.** (p2) [test] (added 2026-12-08) (done 2026-12-08 22:33) 2026-12-08 rescan
    The --print-window tests poll for the ids, zsh_complete.zsh waits for a marker (^U, not ^C, which interrupted the
    completion: 2:36 to 11 s), and tests check their screenshot tools (need_shots) before `run HELPER`.
- [x] **Tests: Xvfb outlives its test on loaded runners; display races; skips CI does not see.** (p2) [test] (added 2026-12-08) (done 2026-12-08 23:12)
    Done: xvfb-run and xvfb_run wait (xvfb_reap, 15 s) for the sandbox's Xvfb; sandbox_procs also finds kwin_x11,
    dbus-daemon, fakedesk and python3; GLAVA_TEST_TOOLS_REQUIRED=1 (tools/ci.sh) fails a skip for a missing tool,
    and CI lists its skipped subtests. Left: the `xvfb-run -a` display race between parallel suites (unconfirmed),
    in "CI and version details".
- [x] **Tests: coverage gaps.** (p3) [test] (added 2026-12-08) (done 2026-12-08 23:48) 2026-12-08 rescan
    Done: man.bats reads the --list kinds from glava; render.bats checks the shipped modules' stages have no gap;
    cli.bats checks meson.build runs every bats suite but asan.
- [x] **Tests: pixel tests for MIRROR_YX and the idle settle.** (p3) [test] (added 2026-12-08) (done 2026-12-09 00:14) Split from "coverage
    gaps". MIRROR_YX is only compiled, never drawn: a pixel test that bars, graph and wave draw along the height.
    The idle settle (1.35.0) has a unit test only: a vu render with `setidle 1` that ends dark.
    Done: MIRROR_YX draws bars and graph along the height (render.bats); the idle settle test found the settle check
    counted dB per frame (a falling peak read as at rest at 1500 FPS): fixed, dB per second, with a 1000 FPS unit test.
- [x] **CI and version details.** (p3) [chore] (added 2026-12-08) (done 2026-12-08 23:47) 2026-12-08 rescan
    Done: version.sh matches only v[0-9]* tags; Arch's git step is -Syu; the weekly run has its own concurrency group,
    and master and tags no longer cancel a run in progress (each release commit gets a full run); the dist job installs
    only what it builds and tests with (`ci.sh deps dist`); bash completes --define= and --config-dir=, bash and fish
    offer --monitor none; zsh_complete.zsh's shebang uses `env -S`.
- [x] **Version stamping and display races.** (p3) [chore] (added 2026-12-08) (done 2026-12-09 00:30) Split from "CI and
    version details". Done: vcs_tag stamps --version from version.sh at each build (5a5a612); the race is its own item.
- [ ] **CI flake: a --pipe buffer test timed out under clang.** (p3) [test] (added 2026-12-09) 6f5c786's clang job:
    "--pipe #request: the buffer settings are checked against each other" hit xvfb_run's 120 s limit (5 lines, 5 s
    of sleeps); 15 runs alone in the same container passed. Watch for it; if it returns, keep glava.log and a ps of
    the sandbox when xvfb_run times out.
    2026-12-10: v1.48.0's tag run, "a failed reload puts back the window it moved", the same 120 s (gcc); 40 runs under
    load passed (here one test hung each run for its own reason: uutils' timeout, fixed). tests/bin/xvfb-run waited for its Xvfb without a limit, which may be it (not shown: 360 TERMs to an
    idle Xvfb all worked); it has one now, and a run out of time prints what was still running and glava's logs.
- [x] **Parallel suites race for an Xvfb display.** (p3) [test] (added 2026-12-09) (done 2026-12-09 07:58) Each suite
    starts `xvfb-run -a`, which picks a free display number by probing: two at once can pick the same one.
    Confirmed: 15 of 480 runs failed with 32 in parallel ("unable to open display", "Authorization required").
    Done: tests/bin/xvfb-run (linked into each sandbox's PATH) starts Xvfb -displayfd, with the cookie for every
    display number in its auth file; 0 of 480 failed. It may also be test 108's clang timeout (the item above).
- [x] **Benchmarks are behind.** (p3) [perf] (added 2026-12-08) (done 2026-12-09 08:56) 2026-12-08 rescan The last
    result was 1.30.0 and the baseline 1.8.0: 1.32's window tables, 1.34's bloom stage and the vu module were never
    measured. Done: 1.40.0 recorded; every module 47-148% faster in fps than 1.8.0. bench-compare's one flag,
    wave cpu_pct +37%, follows the uncapped frame rate (0.045 to 0.042 % CPU per fps); vu has no baseline.
    Re-baselining is left to the user.
- [x] **Use after free in rd_new / glsl_ext.** (p1) [bug] (done 2026-12-04 18:38) upstream #150, causes upstream #147 (`-m <module>` segfaults)
    `struct glsl_ext` in `rd_new` (`glava/render.c`) is reused after `ext_free` (`glava/glsl_ext.c`) frees its buffers;
    valgrind reports it. Fix the ownership, or at least NULL the freed pointers in `ext_free`.
    Workaround upstream suggested: `--request="mod bars"` instead of `-m bars`.
    Fixed in 1.9.2: `ext_free` resets what it frees; any run with two or more requests (`-m` is one) realloc'd the
    freed source-string table. Covered by `tests/asan.bats` (`just test-asan`).
- [x] **Memory leaks in shader preprocessing.** (p3) [bug] (done 2026-12-04 20:53) ASan (`just test-asan` with `detect_leaks=1`) reports leaks
    from `#include` processing (`glsl_ext.c` `directive` -> `ext_process` source-string table, `expand_for` buffers).
    Small and one-time at startup, but they hide new leaks; `tests/asan.bats` runs with `detect_leaks=0` until fixed.
    1.11.2: the preprocessing leaks came from `shaderload` returning early for disabled stages (`#error __disablestage`),
    skipping its cleanup (and leaking an fd and the shader object). Also freed: `#request` buffers, stage
    `pipe_uniforms`, the argument arrays. `tests/asan.bats` runs with `detect_leaks=1` and renders every module.
- [x] **time uniform cannot be bound.** (p2) [bug] (done 2026-12-04 16:27) upstream #139
    `glava/render.c:657` declares `{ .name = "time", ..., .src_type = SRC_SCREEN }`; it should be `SRC_TIME`, which the
    switch at `render.c:2329` already handles. One-line fix; enables animated shaders.
- [x] **Crash without GL_NV_texture_barrier.** (p2) [bug] (done 2026-12-04 16:27) upstream PR #143
    `glava/render.c:2217` calls `glTextureBarrierNV()` unconditionally; NULL on drivers without the extension.
    Guard it (PR #143), and prefer `glTextureBarrier` (GL 4.5 core) when available.
- [x] **Swap interval ignored on Mesa/AMDGPU.** (p2) [bug] (done 2026-12-04 16:27) upstream #144
    `glava/glx_wcb.c:504-537` only tries `glXSwapIntervalEXT`; add `glXSwapIntervalMESA` (and `SGI`) fallbacks so
    `setswap`/vsync works on Mesa.
- [x] **Segfault when no usable GLX visual.** (p2) [bug] (done 2026-12-04 19:40) upstream #173, #141, #174 (GLXBadFBConfig)
    Immediate segfault over remote X, in VMs, and on some drivers instead of an error message. Check FBConfig and
    context creation results in `glava/glx_wcb.c` and exit with a clear message.
    1.10.0: reproduced with Xvfb without RENDER (no visual reports alpha): it aborted with a core dump even for an opaque
    window. Config selection (`pick_config`, `glava/glx_wcb.c`) now accepts an unknown alpha channel for opaque windows,
    falls back from native transparency to an opaque window with a warning, and otherwise exits with a clear message.
    The reported GLXBadFBConfig segfaults themselves were not reproduced (needs remote X or a VM).
- [x] **Custom modules fail with "#version must appear on the first line".** (p2) [bug] (done 2026-12-04 19:10) upstream #261
    Built-in modules compile; user modules in `~/.config/glava/<mod>/` fail. Likely the `glsl_ext.c` preprocessor
    emits something before the user's own `#version` (GLava injects its own header at `render.c:316`). Reproduce and
    either strip a user `#version` or document that modules must not declare one.
    Fixed in 1.9.3: a `#version` before any code is blanked and its number and profile go into GLava's header
    (`glava/glsl_version.c`; `glsl_version_test`, `tests/render.bats`).
- [x] **A missing module renders nothing instead of failing.** (p3) [bug] (done 2026-12-04 20:47) `glava/render.c` "shaders folder ... does not exist!"
    `-m nosuch` prints the message without a newline and keeps running with no stages (an empty window).
    It should be an error listing the modules, as `--list=modules` does.
    1.11.0: exits with an error naming the module and the directory, pointing at `--list=modules`.
- [x] **User modules load only next to a user rc.glsl.** (p3) [bug] (done 2026-12-04 20:50) modules come from the directory the entry was found in
    `--list=modules` and the completions show modules in `~/.config/glava` even when there is no `~/.config/glava/rc.glsl`,
    but then glava loads modules only from the system directory. Either search user then system module directories, or
    list only what will load.
    1.11.1: the module comes from the first config path that has it (user, then system). Its `:` includes still
    resolve against the entry's directory, so a user module that includes a user-only `:file.glsl` needs a user rc.glsl.
- [x] **copy_cfg tests env_ on the full path.** (p3) [bug] (done 2026-12-04 20:46) `glava/glava.c` `strncmp(p, "env_", 4)` compares the source path,
    so `env_*.glsl` files are copied although the code means to skip them. Decide which is intended first: user copies of
    `env_*.glsl` are read before the system ones.
    1.11.0: `rd_new` reads `env_<WM>.glsl` only from the system directory (upstream a38f79e, "prefer system defaults"),
    but `env_default.glsl` from the user's. `--copy-config` now skips the WM presets and still copies env_default.
- [x] **setmirror has no effect in bars.** (p3) [bug] (done 2026-12-04 20:53) upstream #207
    `#request setmirror true` still renders both channels in `bars`. Check `shaders/glava/bars*` for the mirror path.
    Not reproducible here: `setmirror true` gives modules `_CHANNELS 1` and bars then draws one averaged spectrum
    across the width. Only `#define DISABLE_MONO 1` in a (copied) `bars.glsl` keeps two channels. `tests/render.bats`
    checks the define reaches modules.
- [x] **Gradient colors via --pipe.** (p3) [bug] (done 2026-12-04 20:56) upstream #227
    `--pipe=fg --pipe=bg` with a gradient fails; reproduce and document the supported way, or fix the binding.
    1.11.3: a matched `@bind` dropped the character that ended it (`)` in `(@fg:#3366b2)`, or the newline);
    `glsl_ext.c` now parses that character again.
- [x] **Edge padding with bars.** (p3) [bug] (done 2026-12-04 21:03) upstream #215, #200, #168
    Full-width geometry leaves a gap at the left/right screen edges; bar count/width rounding in the bars shader.
    1.11.3: the outermost bar indexed past 1.0 and was culled; bars now index their centers, `(k - 0.5) / N`. What
    remains is the width that does not fill a whole bar section, split over both edges. #168 is window placement
    (fixed by `setforcegeometry`), not the shader.
- [x] **Alpha tied to color brightness.** (p3) [bug] (done 2026-12-04 21:12) upstream #198
    Likely premultiplied-alpha handling in the final blend; check against `setopacity "native"`.
    bars skipped its premultiply stage unless `USE_ALPHA` was set (default 0), so a compositor read straight colors
    as premultiplied. bars now premultiplies like graph, circle and radial; `USE_ALPHA` is gone (tests/render.bats).
- [x] **Desktop mode invisible on some WMs.** (p3) [bug] (added 2026-12-04) (done 2026-12-08 16:50) upstream #258, #199, #201, #238, #157, #4
    `--desktop` window not visible or not transparent (KWin, Openbox xroot, Deepin). Collect per-WM fixes into `env_*.glsl`.
    2026-12-08, reproduced in ubuntu:24.04 containers on Xvfb: Xfce 4.18 (xfwm4 compositing, xfdesktop) shows
    `--desktop` above the desktop, transparent (#199, #258 do not reproduce). Openbox and KWin without compositing
    draw it black: `native` opacity with no compositor. 1.30.0: no `_NET_WM_CM_S<n>` owner falls back to `xroot`
    when the root has a wallpaper pixmap, with a warning (and warns without one); #238 was a config typo. KWin's
    stacking under plasmashell (#157, #4) is left as its own item.
- [x] **KWin: a desktop-type window under plasmashell.** (p3) [bug] (added 2026-12-08) (done 2026-12-08 19:59) upstream #157, #4
    With Plasma, `setxwintype "desktop"` goes behind plasmashell's desktop or shows on one workspace only. Needs a
    Plasma session to test (kwin_x11 alone under Xvfb shows it); an earlier suggestion parents the window under
    Plasma's desktop window (xwinwrap).
    Done 2026-12-08 (kwin_x11 6.6.4 on Xvfb, a private D-Bus and HOME; plasmashell itself needs plasma-desktop, so a
    full-screen desktop-type stand-in): KWin stacks desktop windows in map order, so one mapped after GLava's hides
    it. Both kinds show on every virtual desktop (the "one workspace" half did not reproduce). --desktop on KWin
    (env_KWin: normal + below) was never affected. Now a desktop-type GLava checks _NET_CLIENT_LIST_STACKING each
    second and raises itself when another desktop window is above it; it stays in the desktop layer. Test runs
    where kwin_x11 is installed (not in CI).
- [x] **Pulse capture side effects.** (p3) [bug] (added 2026-12-04) (done 2026-12-08 17:02) upstream #158, #63, #262
    Reports of altered mic sample rate, UPS near zero on Bluetooth A2DP, and audio crackle when the GPU is loaded.
    Upstream planned `PA_STREAM_ADJUST_LATENCY` with server-confirmed buffer attrs in `glava/pulse_input.c` (#63).
    1.16.5: the capture now uses the async API (pa_stream), so the buffer attrs and flags are open to try; not
    changed yet, since none of these was reproduced.
    2026-12-08: #158 reproduced with a PulseAudio daemon (container and tests/pulse.bats): rc.glsl's 22050 Hz
    moves an idle 48000 Hz sink to 44100 Hz, and it stays there (44100 too; 22000 and 24000 do not). PipeWire
    resamples and moves nothing. 1.30.0: on PulseAudio, a rate of the 4000 or 11025 family that the source's rate is
    not a multiple of becomes the closest divisor of it (22050 at 48000: 24000), with a message; the bands use
    the rate captured. #63 and #262 (UPS on Bluetooth, crackle under GPU load) are not reproduced; the async
    capture since 1.16.5 no longer ties reads to rendering.
- [x] **FIFO input pushes silent updates between bursts.** (p2) [bug] (done 2026-12-04 18:43) `glava/fifo.c` adaptive poll timeout
    The timeout is the gap between the last two reads + 1 ms. A writer that sends bursts larger than one read
    (MPD does; the benchmark's first version sent 1024 frames) is drained in back-to-back reads, the timeout
    drops to ~1 ms, and each expiry between bursts shifts the buffer and appends zeros as a new update:
    ~700 UPS instead of ~172, audio data diluted with silence, noisy frame times. Base the timeout on the
    expected period (sample size / rate) or on a moving average, and do not zero-fill until well past it.
    Fixed in 1.9.2 with the unchecked read() and two more found in the same loop: EOF from a closed writer
    busy-looped (pushing the stale buffer as audio), and the blocking open() ignored `terminate`.
    Covered by `tests/fifo_test.c` (`fifo_test`, run by `meson test` and `tests/fifo.bats`).
- [x] **Idle CPU usage.** (p3) [perf] (done 2026-12-04 21:19) upstream #189, #180
    ~10-30% CPU with no audio or when covered. Sleep when the input is silent (closed upstream PRs #48/#49 tried this)
    and lower the default sample rate.
    1.12.0: `setidle SECONDS` (default 3) pauses rendering once the samples stay below -80 dBFS; redraws only on
    resize, move, expose, wallpaper change or `--pipe` input. Silent FIFO on NVIDIA: 14% -> 0% CPU (bars, radial).
    The sample rate is left alone: it sets the frequency range shown, not idle cost.
- [x] **setbufsize and setsamplesize are not range checked.** (p1) [bug] (done 2026-12-04 23:04) `render.c:1265`, `:1279`; `fifo.c:41`; `pulse_input.c:158`
    `-r 'setsamplesize 65536'` (16384 frames over a 4096 buffer) segfaults once FIFO data flows (`size_t keep =
    audio_buf_sz - frames` underflows); `-r 'setbufsize 128'` segfaults in rd_update. A samplesize of 0 is a zero-length
    VLA and a read of 0 taken as EOF (spins); one not a multiple of 4 likely swaps L/R every update. Validate in the
    handlers (samplesize > 0, multiple of 4, samplesize/4 <= bufsize); better, give the request table min, max and
    multiple-of rules and check every integer request against it in one place (setframerate, setavgframes, setbufscale).
    Both segfaults reproduced (exit 139). Found by a review of the fork's changes at 2146189 (2026-12-04); line numbers are that commit's.
    1.16.1: checked in the handlers (bufsize 16..2^20, samplesize a positive multiple of 4, samplerate 1000..384000,
    avgframes and bufscale >= 1) and, after the config, samplesize/4 <= bufsize and bufscale <= bufsize. Not yet a
    table-driven check for every integer request.
- [x] **A fast --pipe writer hangs the render loop.** (p2) [bug] (done 2026-12-04 23:20) `render.c:2071`
    The drain loop runs until the fd is empty; a writer that keeps the pipe full (`yes 'fg = #ffffff' | glava --pipe=fg`)
    means no frame is ever drawn and `alive` never checked: a black window at 99% CPU that SIGTERM does not stop. Give a
    frame a budget (what one read() returned, or N lines) and leave the rest for the next frame. Reproduced.
    1.16.1: one read() (4 KiB) per frame; the rest is parsed in later frames (render.bats, `yes` as the writer).
- [x] **Bad --pipe values set the uniform anyway.** (p2) [bug] (done 2026-12-04 23:54) `render.c:2155-2192`
    vec2/3/4 accept any sscanf result but EOF, and `stdin_parsed` is one static union for every binding, so missing
    components come from the last value parsed, another binding's included (`bg = 1,1,1,1` then `fg = red`: fg turns
    white, no message). int/float use strtol/strtof with no endptr check (garbage is 0; 3000000000 wraps). A line cut at
    127 characters is still applied (the warning says cut, the first 127 are parsed). `\r` stays in the value, so CRLF
    input rejects colors with an invisible-character message and bools fail; tabs around `=` are not skipped. Require
    every field, check endptr, range-check ints, drop cut lines, strip `\r` and tabs, and report each rejected line.
    Probes reproduced; a `name = default` line to reset a binding would fit the same change.
    1.16.2: pipe_parse parses each line into a fresh value (exact component count, endptr, int range, #rrggbb[aa]);
    rejected and cut lines are reported and ignored; `\r` dropped, tabs as spaces. The `name = default` reset is not done.
- [x] **The time uniform counts frames, not seconds.** (p2) [bug] (done 2026-12-05 00:44) `render.c:2584`
    `++gl->time` once per rendered frame, wrapping at timecycle (60): at 60 FPS it wraps every second, it runs at a
    different speed with setframerate or vsync, and it stops with setidle. docs/glava.1:404 says "timecycle seconds".
    Make it wall-clock seconds; stages that bind `time` would keep drawing during idle at a low rate (a setidlefps)
    rather than freeze. Needed by 6. "Colors that change in the shader". No test covers it.
    1.16.2: wall-clock seconds from CLOCK_MONOTONIC, fmod timecycle (validated > 0); render.bats checks rate and wrap.
    Not done: drawing during idle at a low rate (time moves on while paused, the picture does not).
- [x] **SIGTERM, SIGINT and SIGUSR1 are lost while there is no renderer.** (p2) [bug] (done 2026-12-04 23:50) `glava-cli/cli.c:8-15`, `glava.c:333`, `:341`
    The handlers act only through `handle`, NULL until rd_new returns (the WM wait of up to GLAVA_WM_WAIT, shader
    compiling, every reload, all of `--check`): `glava_terminate` swaps NULL and returns, so a TERM then is swallowed and
    the process runs on; it also leaves NULL behind, so a second Ctrl-C during a hung shutdown does nothing. Reproduced:
    no WM, GLAVA_WM_WAIT=6, TERM after 1 s, still running at 12 s. A caller stopping glava early leaks it. Record a
    pending terminate and check it after rd_new and in the WM wait (or restore SIG_DFL after the first signal). The
    handlers also printf, which is not async-signal-safe.
    1.16.2: a terminate or reload without a renderer is kept pending and applied when rd_new returns; the WM wait
    stops on a pending terminate; a repeat TERM/INT over a second later _exits (not SA_RESETHAND: timeout(1)
    sends TERM twice at once and the second killed glava unflushed); the handlers write() to stderr. render.bats sends signals.
- [x] **#include of a directory segfaults.** (p2) [bug] (done 2026-12-04 23:09) `glsl_ext.c:206-207`
    open() succeeds on a directory, mmap fails, and the check is `!map` instead of MAP_FAILED, so ext_process reads
    (void*)-1: `#include "subdir"` (or `":bars"` naming the module directory) exits 139 under `--check`. An empty
    include gets MAP_FAILED too and works only because its length is 0. Check MAP_FAILED, require a regular file after
    fstat, skip mmap for size 0. Reproduced.
    1.16.1: ext_map_file (regular file or EISDIR/EINVAL, "" for empty, MAP_FAILED checked) for #include, the entry,
    env presets and shader stages; -e DIR and an rc.glsl directory crashed the same way. shader_load also leaked its fd.
- [x] **A FIFO source that is a regular file or /dev/null pins a core.** (p2) [bug] (done 2026-12-04 23:10) `fifo.c:103-111`
    poll always says readable and read returns 0; the EOF branch reopens with no sleep and pushes no silence (frozen
    visuals): `-a fifo -s /dev/null` runs a thread at 105% CPU. A FIFO path that does not exist yet (MPD not started)
    calls exit() from the audio thread while the GL thread renders. Require S_ISFIFO or back off on repeated EOF, and wait
    for the path to appear instead of exiting. Reproduced.
    1.16.1: init refuses a path that exists and is not a FIFO (main thread, exit 1); an open failure is reported once,
    silence is pushed and the open retried each period (fifo_test 7 and 8).
- [x] **XDG_CONFIG_HOME empty or relative, or HOME unset, gives wrong user paths.** (p2) [bug] (done 2026-12-05 00:37) `glava.c:68`
    `XDG_CONFIG_HOME=` reads /glava (and `-C` writes there), a relative one resolves against the cwd, and without HOME
    it is /home/.config/glava. The XDG spec says ignore an empty or relative value; fall back to getpwuid() for HOME.
    1.16.2: user_config_path() does both (FHS builds); cli.bats covers it, but only non-standalone builds run it.
    Reproduced through `--help`'s config line.
- [x] **--pipe is not read while setidlehide hides the window.** (p3) [bug] (added 2026-12-04) (done 2026-12-05 01:40) `render.c:1953-1971`, check_fullscreen at ~1939
    The hide branch (and the fullscreen pause before it) returns before the stdin parse, so the writer's pipe fills
    (backdrop's `palette.source: cycle` writes every 250 ms: about 64 KB in a few minutes, then its writes block) and
    every stale line is applied in one frame when sound returns. Drain and parse without drawing on those paths.
    1.16.4: pipe_poll() runs on the minimized, fullscreen-paused and hidden paths too; values stay dirty until a drawn frame uploads them. render.bats: a 200 KB writer finishes while hidden.
- [x] **A reload drops the piped values.** (p3) [bug] (added 2026-12-04) (done 2026-12-05 01:22) `render.c:2669`, `glava.c:805` (`goto instantiate`)
    rd_destroy frees `pipe_values`, so after SIGUSR1 the stages show their `@fg:default` until the writer sends again
    (backdrop sends only on change), while the parser's static state carries over. Keep the last value per binding
    across rd_new. Each reload also waits for the WM again (`xwin_wait_for_wm` in rd_new): 5 s per reload without an
    EWMH WM (suspected).
    1.16.3: rd_save_pipe/rd_restore_pipe carry the values over rd_new; render.bats checks the color after a reload. The WM wait per reload is its own item now.
- [x] **Each reload may wait for the window manager again.** (p3) [bug] (added 2026-12-05) (done 2026-12-05 01:24) `xwin_wait_for_wm` in rd_new
    Suspected from the reload path: without an EWMH WM, every SIGUSR1 reload would wait GLAVA_WM_WAIT (5 s) again.
    Verified on Xvfb: the 5 s wait ran again on each reload.
    1.16.3: xwin_wait_for_wm waits only once per process; render.bats counts the wait messages across a reload.
- [x] **env_*.glsl path buffer sized for the wrong directory.** (p3) [bug] (added 2026-12-04) (done 2026-12-05 01:07) `render.c:1428-1431`, `:1467`, `:1480`
    `bsz` comes from the entry directory's length, but :1467 writes the defaults directory: a short `--config-dir`
    truncates "/etc/xdg/glava/env_i3.glsl", the open fails, and the env_default fallback (:1480) looks only in the entry
    directory, aborting with "Failed to load default presets" for a user or XDG_CONFIG_DIRS directory made without
    `--copy-config`, under `-d` on any WM. Size from the longer path and fall back to the defaults for env_default too
    (as `:` includes and util/ do). Suspected from reading (Xvfb has no WM to report an environment).
    1.16.3: the buffer fits all three paths; env_default.glsl falls back to the install path. render.bats fakes a WM (tests/fake_wm.py) to test both.
- [x] **A missing entry file says no module was selected.** (p3) [bug] (added 2026-12-04) (done 2026-12-05 01:07) `render.c:1536`
    `glava --check -e nope.glsl` prints "No module was selected, edit 'nope.glsl'..." and exits 1. Say that no search
    path has the file, and list the directories searched. Reproduced.
    1.16.3: "No entry file 'X' in any shader directory: <dirs>"; test in render.bats.
- [x] **-C cannot create a missing parent directory.** (p3) [bug] (added 2026-12-04) (done 2026-12-05 01:08) `glava.c:182`
    mkdir is not recursive: a new account without ~/.config, or `-C --config-dir=a/b/c`, aborts with "No such file or
    directory". Reproduced. Also docs/glava.1:183 says env_* files are skipped, but env_default.glsl is copied on purpose.
    1.16.3: copy_cfg creates missing parents (mkdir -p); the man page says env_default.glsl is copied. Test in cli.bats.
- [x] **FIFO input is half the amplitude of PulseAudio's.** (p3) [bug] (added 2026-12-04) (done 2026-12-05 01:41) `fifo.c:52-55` (inherited from upstream)
    s16 samples divided by 65535 give +-0.5 where pulse gives +-1.0: a module draws half as tall on MPD's FIFO and sits
    nearer the idle threshold. Divide by 32768. Suspected from reading.
    1.16.4: s16 / 32768 (full scale +-1.0, as pulse's floats); fifo_test checks full scale.
- [x] **GLAVA_BENCH reports nonsense when stopped during warmup.** (p3) [bug] (added 2026-12-04) (done 2026-12-05 01:08) `bench.c:79`
    t_start and ru_start stay zero, so wall_s is the uptime (44175 s seen) and cpu_pct lifetime CPU over uptime. Report
    0 or null when the warmup did not end. Reproduced.

    1.16.3: wall_s and cpu_pct are 0 when the warmup did not end; test in render.bats.
- [x] **Heap overflow in #expand with a large setavgframes.** (p1) [bug] (added 2026-12-05) (done 2026-12-05 02:30) `glsl_ext.c:359-368`, `render.c:1851`, `:2564`
    The buffer allows 4 digits per index; `setavgframes 12000` overflows it (ASan, reproduced). From 40 the program
    exceeds the texture unit limit and fails to link; `av_utex` names (`char buf[6]`) collide from 10000. Build with
    sbuf, cap setavgframes in its handler (GL_MAX_TEXTURE_IMAGE_UNITS - 3). (review 2026-12-05)
    1.16.6: #expand sizes its buffer from the largest index's digits and checks each write; setavgframes is 1 to 16 (GL 3.3's sampler minimum), so av_utex names cannot collide. asan.bats compiles 16 frames.
- [x] **setopacity xroot kills glava when the window reaches past the screen edge.** (p1) [bug] (added 2026-12-05) (done 2026-12-05 02:29) `xwin.c:431`
    XShmGetImage of a rectangle outside the root raises BadMatch with no handler: Xlib exits. Reproduced with
    `setgeometry 500 300 300 300` on 640x480. Clip to the drawable and fill the rest; check XShmCreateImage/shmat;
    create the segment 0600, not 0777. (review 2026-12-05)
    1.16.6: the copy is clipped to the root drawable (XGetGeometry), the texture allocated black, the copied part uploaded with glTexSubImage2D at its offset; shm segment 0600, a failed XShmCreateImage/shmat falls back to XGetImage. render.bats runs two geometries past the edges. A fully off-screen window is not drawn (it is obscured), as before.
- [x] **A stale _NET_SUPPORTING_WM_CHECK crashes -d.** (p1) [bug] (added 2026-12-05) (done 2026-12-05 02:27) `xwin.c:243`
    The property outlives a crashed or replaced WM; reading _NET_WM_NAME from the gone window is BadWindow, and
    glava exits (reproduced). xwin_wait_for_wm also takes it as a WM. Trap errors around the read (handler + XSync),
    treat failure as no WM. (review 2026-12-05)
    1.16.6: X errors are trapped around the read (handler + XSync) and count as no WM; tests/fake_wm.py can point the check at a gone window. xwin_wait_for_wm still takes the stale property as a WM (it only skips the wait).
- [x] **A `transform` request outside a module crashes.** (p1) [bug] (added 2026-12-05) (done 2026-12-05 02:26) `render.c:1364`
    `glava --check -r 'transform audio_l fft'` dereferences a NULL `current` (reproduced). Add the "needs module
    context" check the `uniform` handler has. (review 2026-12-05)
    1.16.6: the same context check as uniform; test in render.bats.
- [x] **The frame limiter uses CLOCK_REALTIME: a clock step back freezes rendering.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:31) `glx_wcb.c:680`, `render.c:2676`
    An NTP step, resume or `date -s` back by an hour makes the limiter sleep ~3600 s with setframerate > 0
    (reproduced with a shim). Use CLOCK_MONOTONIC and cap the sleep at the frame target. (review 2026-12-05)
    1.16.6: get_timert uses CLOCK_MONOTONIC; the limiter sleeps only for a duration in [0, target). render.bats steps CLOCK_REALTIME back an hour with an LD_PRELOAD shim.
- [x] **shaderload closes its fd twice.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:31) `render.c:277`, `:475`
    The second close is EBADF today (strace), but a driver thread opening a file in between (Mesa's shader cache)
    would lose its descriptor. Drop the close at :475. (review 2026-12-05)
    1.16.6: the close after compiling is gone (the fd is closed once the file is mapped).
- [x] **The CPU FFT runs on its own output in frames without new audio.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 03:02) `render.c:2480-2483`, `:2586`
    transform_fft works in place on glava.c's buffer, refreshed only when `modified`: with setaccelfft false and a
    frame rate above the update rate, frames show the FFT of the FFT (setavgframes 1), or waste one. Run it only when
    modified, on a copy. Found by reading. (review 2026-12-05)
    1.16.6: with setaccelfft (the default) the in-place CPU FFT and its upload run only on frames with new audio; other frames reuse the last average, or the gravity result with setavgframes 1. No test isolates it (it shows only when frames outrun updates); pixel tests and render.bats pass.
- [x] **-r does not override the smoothing requests in smooth_parameters.glsl.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:44) `util/smooth.glsl`, `docs/glava.1:76-83`
    Its #request lines (setfftscale, setavgframes, setsmoothfactor, ...) run while stages compile, after -r, so
    `-r 'setavgframes 5'` loses to the file (reproduced). Mark -r settings as fixed, or apply -r again after the
    stages. (review 2026-12-05)
    1.16.6: the set* requests given with -r are pinned (glsl_ext's pinned list, passed to shaderload and its includes): a #request of the same name in a module's files is skipped. render.bats.
- [x] **Directives inside /* */ comments run.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:45) `glsl_ext.c:500-505`
    `/*\n#request setbufsize 3\n*/` aborts "Invalid buffer size: 3": commenting out a block of requests does not
    disable them (reproduced). Copy `#` as text while in a comment. (review 2026-12-05)
    1.16.6: a # at the start of a line in a block comment is copied as text. render.bats checks a commented-out block and a directive after it.
- [x] **@/: includes change the include directory for the rest of the file.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:50) `glsl_ext.c:195`, `:205`, `:217`
    After `#include "@bars.glsl"`, a following `#include "helper.glsl"` looks in the install path, not the module's
    directory (reproduced). Resolve into a local and pass it only to the child. (review 2026-12-05)
    1.16.6: the directory is resolved into a local and passed only to the child. render.bats.
- [x] **--copy-config skips symlinked files, and never repairs existing links.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:51) `glava.c:250`, `:303`
    A shader directory of symlinks (stow, Nix) copies nothing, exit 0 (DT_LNK). A dangling module link from an older
    install survives -C while -v prints it as created. stat() DT_LNK/DT_UNKNOWN entries; readlink and replace a
    differing link. Both reproduced. (review 2026-12-05)
    1.16.6: links and unknown entries are stat()ed (followed); an existing module link with another target is replaced (-v says what it was), a real directory kept. cli.bats.
- [x] **The GLX version check swaps major and minor and ignores failure.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:36) `glx_wcb.c:446`
    GLX 1.2/1.3 pass the 1.4 check; without GLX it prints uninitialized numbers ("0.-1916231424 available",
    reproduced with -extension GLX). Pass (major, minor), report a missing GLX extension. (review 2026-12-05)
    1.16.6: glXQueryVersion gets (major, minor); a False return reports a display without GLX. render.bats runs Xvfb -extension GLX.
- [x] **Positional arguments are silently ignored.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:52) `glava.c:436`
    `glava radial --pipe fg` loads bars and binds `_` (an optional argument must be attached: --pipe=fg). Error on
    leftover arguments, with a hint for `--pipe NAME`. Reproduced. (review 2026-12-05)
    1.16.6: leftover operands are an error, with a hint after -p/--pipe, -i/--stdin, or for a bare word (-m NAME). cli.bats.
- [x] **A stale GL error aborts --check with a misleading message.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:37) `render.c:394`
    A failed util program link leaves GL_INVALID_VALUE from glGetUniformLocation(0, ...); the next shaderload aborts
    "invalid value while loading shader source" (reproduced). Drain glGetError first; skip lookups for program 0.
    (review 2026-12-05)
    1.16.6: errors are drained before glShaderSource's check; util uniform lookups skip program 0. The compile log is printed without its NUL. render.bats breaks util/smooth_pass.frag.
- [x] **The window icon mapping leaks on each reload and trusts the file.** (p2) [bug] (added 2026-12-05) (done 2026-12-05 02:39) `xwin.c:56`
    Never munmapped (1 -> 6 mappings after 5 reloads, reproduced); mmap/fstat unchecked; a short glava.bmp reads out
    of bounds. munmap, check MAP_FAILED, validate the header against the size. (review 2026-12-05)
    1.16.6: munmap after use; fstat/mmap checked; the header's offset and size are checked against the file (width and height up to 4096). render.bats counts the mappings after 5 reloads and tries a truncated icon.
- [x] **setfullscreencheck installs an X error handler that silences every later error.** (p3) [bug] (added 2026-12-05) (done 2026-12-05 03:28) `xwin.c:289`
    stub_handler is never restored, so X error behaviour depends on an unrelated request. One deliberate handler at
    backend init (log, ignore BadWindow/BadMatch), or save and restore around the call. (review 2026-12-05)
    1.16.7: the trap handler is installed around the check's two property reads (XSync before and after) and the old one restored. render.bats points _NET_ACTIVE_WINDOW at a gone window (xprop, now in CI deps).
- [x] **Click-through shapes only glava's own window while walking its parents.** (p3) [bug] (added 2026-12-05) (done 2026-12-05 04:21) `glx_wcb.c:305`
    Passes `w->w` instead of `win` on every iteration; `parent` is uninitialized when find_parent fails. Decide
    whether frames should be shaped; initialize parent = None. (review 2026-12-05)
    Done (1.17.0): parent starts as None, so a failed XQueryTree ends the walk. Shaping the WM's frame windows is
    dropped: the user has no use for click-through (2026-12-05).
    
- [x] **setswap does nothing with the GLFW backend.** (p3) [bug] (added 2026-12-05) (done 2026-12-05 05:30) `glfw_wcb.c:150`
    glfwSwapInterval runs while requests are parsed, before a context is current. Store it, apply it after
    glfwMakeContextCurrent. Found by reading. (review 2026-12-05)
    1.18.1: set_swap stores the interval, create_and_bind applies it after glfwMakeContextCurrent; an error callback prints GLFW's errors (it had none, so this one was silent: 'Cannot set swap interval without a current OpenGL or OpenGL ES context'); the extras CI job runs the GLFW backend on Xvfb and fails on any GLFW error (checked: fails with the old setswap, passes with the fix).
- [x] **Directive names match by prefix; a bare # line is an error; errors name the next line.** (p3) [bug] (added 2026-12-05) (done 2026-12-05 03:30) `glsl_ext.c:724-726`, `:750`, `:497`
    `#req setbufsize 3` runs as #request; a lone `#` (a GLSL null directive) fails with a raw newline in the
    message; directive errors report line + 1. Reproduced. (review 2026-12-05)
    1.16.7: names must match whole (a lone # then passes through as GLSL's null directive), and directive() gets the directive's own line. render.bats.
- [x] **Request numbers are parsed without an end check.** (p3) [bug] (added 2026-12-05) (done 2026-12-05 03:29) `glsl_ext.c:287`, `:293`
    `setbufsize abc` reports "Invalid buffer size: 0"; `setframerate sixty` silently becomes 0 (unlimited).
    Check the end pointer and report the raw text. Reproduced. (review 2026-12-05)
    1.16.7: integer and float arguments must parse whole (ints in int range); the error names the request and the value. cli.bats.
- [x] **A module without 1.frag passes --check and draws nothing.** (p3) [bug] (added 2026-12-05) (done 2026-12-05 03:31) `render.c:1680-1698`
    Stages are counted from 1.frag up: none gives 0 stages and "check: ok"; a gap drops the stages after it.
    Fail on 0, warn about stages past a gap. Reproduced. (review 2026-12-05)
    1.16.7: no 1.frag is an error; a N.frag past a gap gets a warning naming the missing stage; stage files may be symlinks (DT_LNK). render.bats.
- [x] **circle's smoothing samples two neighbours twice.** (p3) [bug] (added 2026-12-05) (done 2026-12-05 03:31) `shaders/glava/circle/2.frag:16-23`
    a0 = a3 = (x+1, y), a4 = a7 = (x-1, y); the diagonals (x+1, y-1), (x-1, y+1) are never read, so the blur is
    lopsided. Inherited from upstream. (review 2026-12-05)
    1.16.7: graph and wave had the same copy; a3 and a7 now read (x+1, y-1) and (x-1, y+1). cli.bats checks the 8 offsets are distinct.
- [x] **Smaller runtime cleanups from the review.** (p3) [chore] (added 2026-12-05) (done 2026-12-05 02:43) `fifo.c`, `glava.c`, `render.c:757-773`, `glx_wcb.c`
    fifo.c exits from the audio thread on poll/read errors (kills OBS); audio.terminate is a plain int; copy_cfg
    forces umask 022 (copies are 0755); `--config-dir=` (empty) resolves at /; glx XOpenDisplay and glfw
    create_and_bind failures abort() with a core dump; transform_smooth makes b[0] NaN and accepts setsmoothratio 0;
    "Failed to detect the desktop environment!" lacks its newline (render.c:1559). (review 2026-12-05)
    Done: the newline; transform_smooth keeps b[0] and setsmoothratio is 1 or more (below 1 it ran past the
    buffer); an empty --config-dir is an error; backend failures exit 1 instead of abort(); --copy-config keeps the
    umask and copies files 0666 before it; fifo.c reopens after a read or poll error instead of exit(), and
    audio.terminate is _Atomic (1.16.6).

    All parts done in 1.16.6.
- [x] **Pipe commands that ended glava at the next reload.** (p2) [bug] (added 2026-12-08) (done 2026-12-08 15:16) `render.c` pipe_request, keep_override, rd_new, rd_save_pipe
    Review of 1.22-1.27 (2026-12-08): a kept `#request` passed only its type check, so `setbg #ff0000` (live, then
    kept with its #), `uniform`, `settitle ""`, `setbufsize 5`, `mod nosuch` ended glava with status 2 at `#reload`.
    A soft reload made an X pixmap (the icon) that was never freed; `--pipe=background` was lost on a reload; only
    the last `addxwinstate` was kept; gallery.sh --preview exited 1 with no shaders found. Done in 1.28.0.
- [x] **A `#define` that does not compile ends glava at a soft reload.** (p2) [bug] (added 2026-12-08) (done 2026-12-08 15:31) `render.c` rd_new, `glava.c` reload
    `#define BAR_WIDTH abc` then `#reload` exits 2, though the old renderer and its window are still alive. With
    `reuse`, rd_new could count failures (the `--check` path), hand the window back, and glava keep the old renderer,
    drop the define and warn.
    Done in 1.29.0: a soft reload counts compile failures; on one, the window goes back to the running renderer (and
    where it was), and glava.c rolls the overrides back to what that renderer has (`applied`: its own and the live
    requests since), with a `reload_failed` status event. A hard reload's failure still ends glava.
- [x] **CYCLE and HUE colors jump at each time wrap and reload.** (p3) [bug] (added 2026-12-08) (done 2026-12-08 15:49) `render.c` time uniform, `util/palette.glsl`
    `time` wraps every `timecycle` (60 s), so a PALETTE_PERIOD that does not divide 60 (25, 45) jumps; a soft reload
    resets time_start, so the color jumps then too. Pass an unwrapped or reload-stable time to the palette.
    Done in 1.29.0: `cycles` and `timecycle` uniform sources; the palette's phase is fract(time/P + fract(cycles *
    fract(timecycle/P))); the pipe state carries time_start over every reload. Tests fail without each part.
- [x] **Memory grows about 1.2 KB per soft reload.** (p3) [bug] (added 2026-12-08) (done 2026-12-08 16:25) `render.c` delete_gl_objects
    200 `#reload`s with radial on llvmpipe: RSS 106 to 109 MB; fds and threads flat, ASan/LSan clean. Likely Mesa
    caching; check on the NVIDIA driver and with a GL object count before calling it external.
    2026-12-08: not glava's. /proc/PID/smaps over 1200 reloads (llvmpipe): the growth is all in the malloc heap, and
    with MESA_SHADER_CACHE_DISABLE=true it stops after a warm-up (+16 and +92 kB over the next 200-reload blocks,
    against 1-4 KB a reload with the cache on, falling off). Mesa's in-memory shader cache, which it bounds; LSan
    finds nothing and delete_gl_objects matches every glGen*. The NVIDIA driver was not measured (no window on the
    real display here).

- [x] **The vu meters freeze with a stale peak when glava goes idle.** (p3) [bug] (added 2026-12-08) (done 2026-12-08 21:18) found in the 1.34.0 review
    Rendering stops after `setidle` (3 s) of silence, while the held peak is still falling (1.5 s hold, then 20 dB/s):
    the last frame keeps a peak segment lit around -18 VU. Options: render until vu and peak reach BANDS_SILENT_DB
    before going idle when a module uses them (wants_bands), or let peak fall to silence at once on idle.
- [x] **wave has no premultiply stage, and its color math raises alpha.** (p3) [bug] (added 2026-12-08) (done 2026-12-08 21:18) 1.34.0 review
    Every other module premultiplies for native transparency; wave's translucent OUTLINE or PALETTE colors reach the
    compositor as straight alpha. `BASE_COLOR + scalar` (wave/1.frag) also adds to alpha, so a translucent wave turns
    opaque away from its center line. Add the stage and add the brightening to rgb only.
- [x] **graph's COLOR_MODE comment describes bars.** (p3) [docs] (added 2026-12-08) (done 2026-12-08 21:18) graph.glsl:16-19, copied from bars.glsl
    ("a gradient along each bar"); say what each mode does to the graph.

- [x] **A signal during a `--pipe` #reload is lost, or lands in freed memory.** (p1) [bug] (added 2026-12-08) (done 2026-12-08 22:33) 2026-12-08 rescan
    glava.c:1124-1164: the handle (`*ret`) still points at the old renderer while `rd_new(..., rd)` compiles and
    after `rd_destroy` on the hard path. SIGTERM during a soft reload sets the old renderer's `alive`, which
    `next` replaces: the terminate is lost (a systemd stop waits for its KILL). On the hard path, a signal during
    `goto instantiate` writes to the freed renderer. SIGUSR1 during a good soft reload leaves `reload` set, so the
    next terminate reloads. Fix: store NULL in the handle before `rd_new(reuse)` and `rd_destroy`, so signals go to
    `pending`.
- [x] **The OBS plugin ends its own first start.** (p2) [bug] (added 2026-12-08) (done 2026-12-08 22:33) 2026-12-08 rescan glava-obs/entry.c: create, then update,
    then glava_join, then glava_terminate with a NULL handle sets `pending` = PENDING_TERMINATE, never reset;
    glava_entry consumes it and destroys the renderer, leaving the handle dangling for later glava_sizereq and
    terminate. Done: glava_join terminates only a GLava that started, and glava_entry clears `pending` when it
    returns (not at its start: a TERM before the first renderer must still end the CLI).
- [x] **The OBS plugin ignores its "GLava options" property.** (p3) [feature] (added 2026-12-08) (done 2026-12-09 05:14)
    Done: wordexp (WRDE_NOCMD) splits the property into argv; options.c allows -v -a -s -D -r -e -m --config-dir
    --strict (unit tested, no libobs); the plugin replaces glava_abort/glava_return so an error stops the source
    instead of OBS, and glava_wait_until gives up when it stopped. Built in an Arch container with obs-studio; not
    run inside OBS (an untested runtime path: try it on a host with OBS).
- [x] **Errors on GLava's audio thread still close OBS.** (p3) [bug] (added 2026-12-09) (done 2026-12-09 05:32) Split from
    the OBS options item. Done: init's errors (fifo, pulse) go through glava_abort / glava_config_abort on
    glava_entry's thread; the capture thread sets audio->failed, which the render loop turns into glava_abort; the
    plugin ends the audio thread (glava_stop_audio) before its longjmp leaves glava_entry's frame.
- [x] **A pipe `#define` or `#request` can still end glava at a soft reload.** (p2) [bug] (added 2026-12-08) (done 2026-12-08 23:37) 2026-12-08 rescan
    pipe_define accepts any value; at #reload a bad one (`#define COLOR #zz`, `@nosuch` without a default) reaches
    ext_process's parse_error, which exits 2: 1.29.0's undo only counts GLSL compile failures. Likewise
    `#request mod` of an image module on GL 3.3 (images_setup). The man page says glava keeps running. Make
    preprocessor and request errors recoverable while a soft reload runs (an error flag counted as
    check_failures does), or check a #define's value when it arrives. (setversion and setshaderversion are checked
    on arrival since 1.37.0.)
    Done: during a soft reload glava_config_abort longjmps back to rd_new (glava_config_recover), which fails the
    reload: before the window takeover it frees what it made, after it the window goes back. A hard reload (new
    window) still exits 2. Each level that allocates (ext_process, #include, a request's arguments, shaderload,
    the stage loop) frees its own and passes the jump on: no leak (asan.bats, leak detection on).
- [x] **Monitor following and the desktop raise stop while idle.** (p2) [bug] (added 2026-12-08) (done 2026-12-08 22:33) 2026-12-08 rescan render.c: the idle return
    (3314-3345) skips the once-a-second block (place_window, force_geometry, the KWin raise). After setidle's
    silence an unplugged monitor or a plasmashell restart leaves glava misplaced or covered until sound returns.
    Run that block on the idle and hidden paths too. Tests pass `setidle 0`, so they miss it.
- [x] **graph never premultiplies.** (p2) [bug] (added 2026-12-08) (done 2026-12-08 22:33) 2026-12-08 rescan graph/4.frag (premultiply) is disabled when
    ANTI_ALIAS is 0, the default, and ANTI_ALIAS asks for xroot or none, where premultiply disables itself: a
    translucent PALETTE or 2.frag's highlight reaches the compositor straight (upstream #198, fixed for bars), and
    bloom (5.frag) takes it as premultiplied. Make 4.frag unconditional; then the AA note in graph.glsl goes. The
    done item "bars now premultiplies like graph" was wrong about graph.
- [x] **A piped name no stage uses is silently ignored.** (p2) [bug] (added 2026-12-08) (done 2026-12-08 22:33) 2026-12-08 rescan Since 1.35.0 `-D PALETTE=... 
    --pipe=fg` binds nothing (the installed palettes carry @fg; a custom one does not) and fg's values go nowhere,
    with no warning; the same for any misspelled --pipe name. Warn (and a status event) when a --pipe name matches
    no _IN_ uniform in any stage (render.c around 2400).
- [x] **Small C issues.** (p3) [bug] (added 2026-12-08) (done 2026-12-08 23:37) 2026-12-08 rescan
    Done: the exit event's status for the audio backends' exit(); colors take 3, 6 or 8 digits; request integers
    are decimal (0x for hex); the give-up path frees gl->monitor; no read past a source ending in `#`.
- [x] **X and GL edge cases from the rescan.** (p3) [bug] (added 2026-12-08) (done 2026-12-09 00:50) Split from "Small C
    issues". Done: xwin_copyglbg converts formats with no GL type (ximage.c, unit tested) and takes depth 32; a stale
    _XROOTPMAP_ID falls back to the root (confirmed: BadDrawable before); a context the driver cannot create is a
    config error, not an X error (confirmed: BadMatch before).
- [x] **Large VLAs on OBS threads (unconfirmed).** (p3) [bug] (added 2026-12-09) (done 2026-12-09 01:23) Split from "X and GL
    edge cases". Confirmed: a 1 MiB setsamplesize segfaulted on a 512 KiB stack (fifo.c's buffer). Done: fifo.c's
    buffer and render.c's nlb/nrb are on the heap (nlb's width is capped by GL_MAX_TEXTURE_SIZE, which is now a
    config error instead of "Error in frambuffer state").
- [x] **graph's JOIN_CHANNELS joins the wrong bins.** (p3) [bug] (added 2026-12-08) (done 2026-12-08 23:37) 2026-12-08 rescan graph/1.frag: `middle` samples the
    left channel at idx 1 (its highest bin) and the right at 0, so the joined center pulls toward half the right's
    bass whatever DIRECTION is (upstream 140d98b). Compute it under `#if JOIN_CHANNELS` only (6 smoothed samples a
    pixel otherwise).
- [x] **Shader portability and cost.** (p3) [perf] (added 2026-12-08) (done 2026-12-08 23:42) 2026-12-08 rescan
    Done: DRIFT_STOPS drifts the first 8 stops of a longer PALETTE (no index past `order`); graph sets `pixel` in
    main (a global initialized from a uniform).
- [x] **Shader cost left from the rescan.** (p3) [perf] (added 2026-12-08) (done 2026-12-09 00:29) DRIFT_STOPS 1 shuffled
    twice for k and twice for k + 1 on every lit pixel. Done: k and k + 1 share their rounds (2 shuffles, 3 at a
    round's end), the same sequence (checked against the old code over 300 periods, 1-10 stops).
- [x] **wave uploads audio_r with CHANNEL LEFT.** (p3) [perf] (added 2026-12-09) (done 2026-12-09 09:18) Split from "Shader cost left from
    the rescan". wave requests audio_r (a wrange transform and a texture upload a frame) even with CHANNEL LEFT:
    glsl_ext does not evaluate #if, so the request cannot be made conditional in the shader. Needs #if support
    around #request (design: which subset of the preprocessor glsl_ext evaluates), or a request dropped when no
    stage reads the uniform after compiling (glGetUniformLocation -1).
    Done (chosen 2026-12-09): after linking, a 1D sampler bind whose location is -1 is dropped; -v names it.
- [ ] **Wayland backend.** (p3) [feature] (added 2026-12-04) upstream #250, #257, #244
    Fork Teenarp2003/glava-wayland (10 commits, 2026-06) adds `glava/wayland_wcb.c` with wlr-layer-shell
    (background layer, input passthrough), plus `docs/WAYLAND.md` and a pywal contrib. Review it as the base rather than
    starting over; it also carries the two GCC build fixes above. Click-through on Wayland (#257) comes with layer-shell.
    2026-12-08: boredhero/glava-wayland (a fork of it, 2026-11) adds named Wayland outputs and KDE multi-monitor desktop
    bars (`3c3b3e5`, wayland_wcb.c), Plasma panel offsets (`7a4e47f`) and a contrib/kde manager; review its output
    selection with the base (also "Pick the monitor"). Roonil/WayVes, a Wayland visualizer, is another reference.
    2026-12-08: deferred to p3, to start later as its own planned project.
- [x] **Select audio device on the command line.** (p2) [feature] (done 2026-12-04 20:46) upstream #210, #211
    Expose the `setsource` request as a CLI flag. 1.11.0: `-s, --source`.
- [x] **An explicit setsource is not pinned.** (p3) [bug] (added 2026-12-04) (done 2026-12-05 01:53) the server moves it when the default sink changes
    Checked 2026-12-04 on private servers (PulseAudio 17, and PipeWire 1.6 with WirePlumber 0.5, device monitors off):
    with `setsource sinka.monitor`, `pactl set-default-sink sinkb` moved glava's record stream to sinkb.monitor. A
    device named at stream creation is not kept as a preference. Needs `PA_STREAM_DONT_MOVE`, which `pa_simple`
    cannot pass: port the capture to the async API (pa_stream). The same check showed `setsource auto` already follows
    the default sink on both servers, so upstream #21 (2018, PulseAudio 11) needs no code; that item was dropped.
    1.16.5: capture ported to pa_stream on a threaded mainloop; a named source gets PA_STREAM_DONT_MOVE, auto follows the default. A gone source or server is waited for with silence (as the FIFO backend). tests/pulse.bats runs a private PulseAudio server.
- [x] **Pick the monitor.** (p3) [feature] (added 2026-12-04) (done 2026-12-08 19:20) upstream #243; geometry percentages, upstream #146
    Allow `setgeometry` relative to a named output (XRandR) and in percent.
    Done (decided 2026-12-08: a setmonitor request, percent of the monitor else the screen, re-placed on change):
    `setmonitor NAME|primary|INDEX|none` and `--monitor`, `setgeometry` in pixels or N%, `--list=monitors`; both
    live on --pipe. XRRGetMonitors (RandR 1.5) once a second while a monitor or a percentage is in use; a monitor
    that is gone warns once (status event `monitor`) and the window stays; `placed` events. Tests use an
    LD_PRELOAD XRRGetMonitors shim, since Xvfb and Xephyr ignore xrandr --setmonitor. New build dep: libXrandr.
- [x] **--define on the command line.** (p3) [feature] (done 2026-12-04 22:01) upstream #254
    Like `--request`, but for `#define` overrides (colors etc.) without copying shader files.
    1.14.0: `-D/--define NAME=VALUE` rewrites every object-like `#define NAME` before parsing (colors and binds
    in the value work); a name nothing defines warns.
- [x] **Shaders use STDIN color when piped.** (p3) [feature] (done 2026-12-04 22:46) upstream branch `shaders-accept-stdin-if-available` (4 commits)
    `bars`, `circle`, `radial`, `wave` use piped color input when present. Small, self-contained; rebase onto master.
    Already the case: the 2019 branch adds `#if USE_STDIN` blocks, superseded by the `@fg:`/`@bg:` binds every module
    (and graph) declares, which `--pipe=fg` fills. Nothing to port.
- [x] **Hide when silent.** (p3) [feature] (done 2026-12-04 22:13) upstream #177; pairs with idle CPU work above
    1.15.0: `setidlehide true` clears the window to the background color while idle (transparent with native
    opacity); clearing instead of unmapping keeps tiling WMs from re-tiling.
- [x] **Respect XDG_CONFIG_DIRS.** (p3) [feature] (done 2026-12-04 22:20) upstream #140
    System shaders path is fixed at build time (`SHADER_INSTALL_PATH`, `glava/glava.c:58`); search `$XDG_CONFIG_DIRS`
    entries for `glava/` before the compiled-in default.
    1.15.0, choice (a): search order user, $XDG_CONFIG_DIRS/glava..., install path (kept last, since rd_new takes
    the last path as the defaults). Needed the : include and util/ fallback to the defaults (glsl_ext.c, render.c).
- [x] **Shader ideas from upstream.** (p3) [feature] (added 2026-12-04) (done 2026-12-08 20:34) mirrored/split bars (#191, #178), axis rotation (#217),
    VU meter (#208), volume bloom (#204), auto color cycling (#169), alternate radial (#58)
    2026-12-08 review: #178 (left channel on the left half) and #191 (highs in the center, lows mirrored at the
    sides: bars' DIRECTION 0) already work in bars and graph; bars has MIRROR_YX/FLIP for vertical; #169 is done
    (CYCLE, HUE, DRIFT). Decided 2026-12-08: (1) a "Layouts" section in configuration.md and gallery presets for
    split, mirrored and vertical layouts; (2) MIRROR_YX and FLIP in graph and wave, with bars' names and meaning;
    (3) a VU meter module: L/R levels with VU ballistics (300 ms) and peak hold computed in C, as uniforms; analog
    needles and an LED ladder, one STYLE setting; (4) bloom: util/bloom.frag as a last stage in bars, graph,
    radial, circle and wave, off by default (BLOOM 0.0 disables the stage), a blur of the bright parts added back,
    scaled by BLOOM and the music's level. #58 is its own item.
    Done in 1.34.0: graph's existing INVERT is its flip (FLIP would have duplicated it); wave, symmetric about its
    axis, needs none. Bloom blurs the whole image rather than only its bright parts: modules draw on black, so the
    result is the same, with one pass fewer.
- [x] **Decide: should the vu meters read the level before setautogain?** (p3) [feature] (added 2026-12-08) (done 2026-12-08 21:18) 1.34.0
    autogain_apply (glava.c) runs before rd_update, so vu_l/vu_r/peak_* read the gained signal: they agree with what
    the other modules draw, but a meter no longer shows the real level. Documented as is in configuration.md. The
    alternative: bands_update measures the levels before the gain (a copy, or the gain factor kept to divide by).
    Decided 2026-12-08: the captured level. Done in 1.35.0 (bands.input_gain, divided out).
- [x] **Module parity: setmirror, channels and offsets.** (p3) [feature] (added 2026-12-08) (done 2026-12-08 21:36) 1.34.0 review
    Only bars honours `_CHANNELS` (setmirror's mono) with DISABLE_MONO; graph, radial and circle draw two identical
    halves. circle lacks radial's CENTER_OFFSET_X/Y and BASS_PULSE. wave reads only audio_l: a `CHANNEL` (L, R, mid)
    or stereo (two waves). vu could show one meter when `_CHANNELS == 1`. Small each; graph's mono layout is medium.
    Done in 1.36.0: circle's offsets and pulse, wave's CHANNEL (LEFT, RIGHT, MIX; stereo left out), vu and graph mono.
    radial and circle stay mirrored under mono: their halves are symmetric already, and a one-spectrum ring would be a
    layout of its own.
- [x] **Move bars onto util/orient.glsl.** (p3) [refactor] (added 2026-12-08) (done 2026-12-08 21:36) bars/1.frag:33-43 keeps its own AREA macros, which
    orient.glsl took from it; one implementation for bars, graph and wave.
- [x] **vu: layout and needle peak.** (p3) [feature] (added 2026-12-08) (done 2026-12-08 21:36) 1.34.0 review
    `LAYOUT AUTO|SIDE|STACK` (today the window's aspect ratio decides, which surprises near square), `FLIP` for the
    ladder's direction, and a thin second needle at the held peak in NEEDLE. Small each.
- [x] **Bloom: tint and quality.** (p3) [feature] (added 2026-12-08) (done 2026-12-08 21:36) 1.34.0 review
    `BLOOM_COLOR` (default: the source's color) for a neon glow; 32 nearest-filtered taps at a large radius may look
    dotted around 1-pixel lines (wave, circle, graph's outline): check, and sample with linear filtering or a
    two-pass separable blur if so.
    Done in 1.36.0: BLOOM_COLOR (by its alpha). The taps did draw copies of a thin line at radius 24: they now turn
    by a per-pixel noise angle (fine grain instead); a separable blur would need a stage that can see the image
    before it.
- [x] **An @fg2 binding for the gradient's second color.** (p2) [feature] (added 2026-12-08) (done 2026-12-08 21:18) asked by backdrop
    So `--pipe=fg2:vec4` keeps its default until the first value, as fg does (1.21), and backdrop can bind fg, fg2 and
    background from the start rather than replace COLOR (a restart the first time a gradient is set). Design open:
    bind the palette's colors (`PALETTE @fg:#3366b2, @fg2:#a0a0b2`: HEIGHT is then the fg-to-fg2 gradient and every
    COLOR_MODE keeps working, but a piped fg stops meaning the whole COLOR), or a separate gradient expression.
    Ask the user; tell backdrop the version (GLAVA_FEATURES `fg2Binding`).
    Decided 2026-12-08: bind the palette, with `@fg2:(@fg:...)` so fg alone stays one color. Done in 1.35.0; it
    needed a glsl_ext fix (a binding in a binding's default left the outer unbound).
- [x] **Live requests and status events from the rescan.** (p3) [feature] (added 2026-12-08) (done 2026-12-09 01:45)
    Done: setframerate is live; status events `idle` (on, off) and `monitor` present. setmirror stays a reload
    request: it sets the audio input's channel count when it opens and the shaders' _CHANNELS, so applying it means
    a reload (which reopens the audio when it changes); `#request setmirror true`, then `#reload`, does that.
- [x] **Module ideas from the rescan.** (p3) [feature] (added 2026-12-08) (done 2026-12-09 07:23) 2026-12-08 rescan
    vu's LAYOUT AUTO by STYLE; circle's SPECTRUM and LEVEL; a @bg binding in circle; gallery presets for
    BLOOM_COLOR, vu PEAK_NEEDLE and STACK, wave CHANNEL MIX; presets/two-pass-glow's wrapping and alpha. Done: all
    of them (circle INNER is the bg binding; AUTO stacks LEDS in a wide window, chosen 2026-12-09).
- [x] **Alternate radial module.** (p3) [feature] (added 2026-12-08) (done 2026-12-09 09:49) upstream #58
    Smoke and beat-driven particles around a ring (the video in #58). Trails need state between frames: the image
    textures (1.32.0) or the previous frame's output. Design after the other shader ideas.
    Done (stateless, GL 3.3, chosen 2026-12-09): the halo module; its smoke showed the bloom blend bug, fixed.
- [x] **CPU FFT path still in render.c.** (p3) [refactor] (added 2026-12-04) (done 2026-12-05 07:10) `glava/render.c:2176` marked for replacement by GLSL FFT
    Keep it if it is the fallback for GL < 4.3; otherwise remove.
    1.19.0 dropped GLFFT, so the CPU FFT is the only FFT: kept; the replacement marker went with GLFFT.
- [x] **Preset gallery: browse and preview example configurations.** (p2) [feature] (added 2026-12-04) (done 2026-12-08 11:39) requested 2026-12-04
    A set of example presets that show the breadth of GLava's settings (each module; gradients and GLSL colors; PX and
    setreference; smoothing and gravity; --pipe-driven colors; desktop/transparent windows; multi-pass user modules),
    each one small and focused on what it demonstrates. Each preset records, besides its files, which settings make the
    effect it shows (the requests, -D overrides or changed lines against the installed defaults), so the preview can
    say exactly what to change to get it. A browser: a persistent fzf window listing the presets, the preview pane shows
    the description, the highlighted settings and the diff against the defaults; Enter runs the preset in its own
    GLava window (its own --config-dir, so presets never touch ~/.config/glava) and the list stays open, replacing or
    adding windows. Open choices: where presets live (`presets/` in the repo, installed with the shaders?), a manifest
    format (a header comment in each preset's rc.glsl vs a separate file), how the runner is shipped (a script in
    tools/, a `glava --list=presets`, a just recipe), test audio for a silent machine (a FIFO fed with a generated
    signal), and a check that every preset still compiles (`--check` in the test suite).
    1.25.0 (decided 2026-12-08): presets/NAME.preset (`# title:`, `# shows:`, `# pipe:` headers, then one argument per
    line; NAME/preset beside its own module files), installed to datadir/glava/presets; examples/gallery.sh with fzf
    (`just gallery`); Enter replaces the last window, alt-enter adds, ctrl-x closes all; ctrl-s switches new windows
    to a generated signal (python3, on a FIFO). 15 presets; render.bats runs --check --strict on each.
- [x] **Pipe the background color, not only the outline.** (p2) [feature] (added 2026-12-05) (done 2026-12-05 04:01) modules' `@bg` bindings, `setbg`
    In bars, graph, radial and wave `@bg` drives the outline; tools piping a pywal-style fg/bg pair expect bg to be
    the background, and setbg cannot be piped. A BACKGROUND @bg: define or a pipe binding for setbg. Small-medium.
    (review 2026-12-05)
    1.17.0: --pipe=background (reserved name, vec4 only) sets the clear color as setbg does; no uniform. Chosen 2026-12-05 by the user over renaming @bg, which would break configs. render.bats checks the pixels.
- [x] **glava --list=defines MODULE.** (p2) [feature] (added 2026-12-05) (done 2026-12-05 05:02) `cli_info.c`
    Each module setting with its default and comment, so completions can offer -D NAME= and drivers and the preset
    gallery can build UIs without parsing GLSL. Medium. (review 2026-12-05)
    1.18.0: `--list=defines` with -m (operands are errors since 1.16.6), bars without it; NAME, value and the comment above as tab-separated fields; a missing settings file exits 2. -D completes NAME= in zsh, bash and fish. cli.bats, completion.bats.
- [x] **Pipeable numeric settings by default.** (p3) [feature] (added 2026-12-05) (done 2026-12-05 05:58) `shaders/glava/*.glsl`
    e.g. `AMPLIFY @amp:PX(300)`, `GRADIENT @grad:...`, so a driver changes sensitivity live with --pipe=amp:float:
    part of "Change settings without a restart". Small. (review 2026-12-05)
    1.19.0: names are the settings in lower case (decided 2026-12-05): 23 settings in the five modules, PX(@name:v) so piped values scale like the defaults; #if switches and radial's NBARS (a const) stay #define. Needed the glsl_ext '.' fix for decimal defaults. A piped binding reads 0 until written (documented; making it start at its default is open).
- [x] **setprintframes off by default.** (p3) [feature] (added 2026-12-05) (done 2026-12-05 05:11) `shaders/glava/rc.glsl`
    An FPS line every second on stdout floods the journal under systemd or autostart (debug builds only print it;
    check what release builds do before changing). Small. (review 2026-12-05)
    1.18.0: release builds printed it too; rc.glsl and render.c's default are false now, -r 'setprintframes true' turns it on. Nothing parsed it (bench reads GLAVA_BENCH, backdrop nothing); render.bats already asked for it.
- [x] **A systemd user unit and an autostart .desktop file.** (p3) [feature] (added 2026-12-05) (done 2026-12-05 06:13)
    With Restart=on-failure and the -d example; most users run glava as a desktop widget. Small. (review 2026-12-05)
    1.20.0: dist/glava.service.in (datadir/systemd/user, installed not enabled, Restart=on-failure, RestartPreventExitStatus=2 for config errors, PartOf graphical-session.target) and dist/glava-autostart.desktop.in (an example in datadir/glava/glava.desktop, not /etc/xdg/autostart); tests/session.bats (systemd-analyze verify, desktop-file-validate; both added to ci.sh deps).
- [x] **examples/ with driver scripts.** (p3) [feature] (added 2026-12-05) (done 2026-12-05 06:15)
    pywal/wpgtk colors, MPD per-song colors, swapping presets with pkill -USR1; the docs show only one-liners. Small.
    (review 2026-12-05)
    1.20.0: pywal-colors.sh (fg/bg, polls mtime:size), mpd-album-colors.sh (hue from the album's checksum, mpc idle), volume-amplify.sh (amplify inversely to the default sink's volume, pactl subscribe; uses 1.19.0's pipeable amplify), presets.sh (moves a --config-dir link, pkill -USR1). tests/examples.bats with fake mpc/pactl/pkill; shellcheck in lint; README section.
- [x] **Release artifacts from CI.** (p3) [feature] (added 2026-12-05) (done 2026-12-05 07:18) `.github/workflows/`
    On a tag, attach a source tarball (with VERSION, so no tags are needed) and a built binary; complements
    "Packaging for the fork". Medium. (review 2026-12-05)

    1.22.0: source tarball only (decided 2026-12-05): tools/ci.sh dist / just dist (build-dist/glava-X.Y.Z.tar.gz + .sha256, deterministic, built outside git with --version checked, tag must match VERSION); ci.yml dist job on every push, release job on tags attaches both after all jobs pass.
- [x] **Image textures for image load/store shaders.** (p3) [feature] (added 2026-12-08) (done 2026-12-08 18:35) Roonil/NCS_Spectrum_GLava needs a patched render.c
    That module (64 stars) needs GL 4.2+ image load/store: an RGBA32F image and an R32UI atomic image, bound to
    image units 4 and 5. Its users patch render.c; BaiduNano/glava-ncs carries the patch hardcoded in rd_new. A
    `#request` declaring an image texture (name, format, unit, sized to the framebuffer, cleared each frame or
    kept) would run it unpatched, with a clear error below GL 4.2 (`setversion 4 5`, `setshaderversion 450`).
    Done (decided 2026-12-08: both paths, and timecycle 0 accepted): `#request image NAME FORMAT` (glava picks a
    unit from the top and sets the uniform in every stage) and layout(binding = N, FORMAT) image declarations found
    in each stage's source; window-sized, zeroed on create and resize, bound each frame, a memory barrier after each
    stage. NCS_Spectrum_GLava runs unmodified with setversion 4 5 / setshaderversion 450 (GTX 960, 60 FPS at
    500x500). It also needed `timecycle 0` (never wraps, upstream's behavior), refused here since 1.29.0.

## 4. Docs

- [x] **README points to upstream and a dead image host.** (p3) [docs] (done 2026-12-04 22:23) `README.md` links jarcode-foss issues and wiki
    The WM compatibility table uses 16 `placehold.it` images that no longer resolve. Replace with text markers, add a
    fork note, list qtile (#241), dwm (#212) and Hyprland results, and the NVIDIA hybrid-graphics workaround
    `nvidia-settings -a "FSAAAppControlled=0"` (#165).
    Done: fork note, text markers, qtile and dwm rows, NVIDIA note; dropped the dead gfycat banner. Hyprland left out:
    no results to cite.
- [x] **Document build dependencies per distro.** (p3) [docs] (done 2026-12-04 22:22) README lists no package names
    meson, ninja, libpulse, libX11, libXext, libXrender (GLX backend), a GL implementation; optional libglfw, libobs,
    and lua + lgi + luafilesystem for glava-config. Fix the Debian package name (upstream PR #259: `liblua5.3-0`).
- [x] **Man page.** (p3) [docs] (done 2026-12-04 16:43) upstream #103; `docs/glava.1`, checked against `--list=options`/`requests` by `tests/man.bats`.
- [x] **Colored --help.** (p3) [feature] (done 2026-12-04 16:43) notifyd-style sections, `--color`, `NO_COLOR`; fixed the backend list mislabel.
- [x] **Shell completions.** (p3) [feature] (done 2026-12-04 16:43) zsh/bash/fish via `glava --completion=SHELL`, dynamic through `glava --list=KIND`.
- [x] **fifo_test flakes under heavy load.** (p3) [test] (done 2026-12-04 22:36) failed once in the Ubuntu clang container (2026-12-04) while
    three containers and an ASan build ran at once; 8/8 passes alone. "gaps between bursts are not filled with silence"
    needs each 20 ms pause to stay inside the 50 ms grace period (`tests/fifo_test.c:163`). Measure the writer's
    actual gaps and skip that assertion when the writer itself overran, instead of widening the window.
    Done: silence counts only while the monotonic time since the burst's last write is under 40 ms. Under 24 busy
    loops on 12 CPUs: old test 1/12 failed, new 0/12; a 5 ms grace mutation still fails it.
- [x] **fish completion untested.** (p3) [test] (done 2026-12-04 22:59) fish is not installed on the dev machine; `tests/completion.bats` skips it.
    1.16.1: CI installs fish (both distros); the fish tests mirror zsh/bash and pass on fish 3.7 and 4.9.
- [x] **Bundle the upstream wiki.** (p3) [docs] (done 2026-12-04 23:00) configuration docs live only in the upstream GitHub wiki
    Copy the relevant pages into `docs/` so the fork does not depend on upstream staying online.
    1.16.1: the wiki is one page (Home, 2019); `docs/configuration.md` adapts it: config dirs and fallback, PX/setreference,
    piping (`_` for value-only lines), and a module example using only the fft transform that `--check` compiles.
- [x] **fifo_test runs twice, once alongside the render tests.** (p2) [test] (added 2026-12-04) (done 2026-12-05 00:53) `meson.build:244` vs `:256`, `tests/units.bats:15`
    fifo_test is registered `is_parallel: false` so load cannot delay its reader, but units.bats runs the same binary
    again as a suite meson runs in parallel with render.bats (Xvfb and llvmpipe), undoing the flake fix. Skip it in
    units.bats under meson (MESON_TEST_ITERATION) or make that suite serial.
    1.16.2: units.bats skips it when MESON_TEST_ITERATION is set; bats run directly still runs it.
- [x] **Tests that cannot run, or always skip in CI.** (p2) [test] (added 2026-12-04) (done 2026-12-05 01:01)
    render.bats:583 (XDG_CONFIG_DIRS module) can never run: setup() skips unless standalone and the test skips when
    standalone. units.bats:25-27 (exec stack) always skips for clang builds (crt `.comment` says GCC, and
    `clang -Q --help=common` fails). bench.bats:104 needs GLAVA_TEST_RENDER=1, never set in CI. asan.bats skips under
    meson test (GLAVA_ASAN unset) and counts as passed.
    1.16.2: the XDG render test moved to cli.bats (the install CI job runs it); the exec-stack test runs for clang
    builds (.comment says "clang version"); asan.bats left meson's suite list. bench.bats's render test stays opt-in
    (GLAVA_TEST_RENDER=1, a real GPU), on purpose.
- [x] **CI builds only standalone debug binaries.** (p2) [test] (added 2026-12-04) (done 2026-12-05 03:27) `.github/workflows/ci.yml:16-20`, `tools/ci.sh:38`
    Never covered: an installed build (cli.bats:255 and :267 then never run), `meson install`/uninstall (would have
    caught the RUNPATH and prefix items above), a release build, `-Dglfw=true`, `-Dobs=enabled` (libobs-dev 30 is in
    ubuntu:24.04), clang with ASan, the full suite under ASan (only asan.bats's 4 tests), `just lint`. One job building
    a release, installing to a scratch prefix, running the bats suites against it and uninstalling, plus build-only
    glfw and obs jobs.
    Partly done in 1.16.2: `tools/ci.sh install` (a CI job) builds a release into a scratch prefix, checks nothing lands
    outside it and that it runs without LD_LIBRARY_PATH, runs cli/completion/man against it, and uninstalls. Still
    open: clang ASan, the full suite under ASan. Also in 1.16.2: an Arch "extras" job runs the lint (`tools/ci.sh lint`,
    which `just lint` now calls) and builds with -Dglfw=true -Dobs=enabled.
    Done in 1.16.7: an Ubuntu clang ASan job (libclang-rt-dev in deps), and `tools/ci.sh asan` runs every suite
    on the ASan build after asan.bats (leaks off, ASan errors exit 86).
    All parts done (1.16.7).
- [x] **No test sends a signal.** (p2) [test] (added 2026-12-04) (done 2026-12-05 01:04) SIGUSR1 reload and SIGTERM
    Reload destroys and recreates the renderer and window (`goto instantiate`), where use-after-free and leaks would
    show, and it is the path a live settings change would use. Under Xvfb with `--print-window`: SIGUSR1, expect a second
    id and still rendering; SIGTERM, expect exit 0; the same under ASan. Also untested: the time uniform, the texture
    barrier fallbacks, a continuous pipe writer, bad or partial vec values.
    Partly done in 1.16.2: render.bats sends TERM during the WM wait and USR1 then TERM to a running glava (exit status,
    messages). 1.16.2: --print-window's second id after a reload (render.bats), two reloads then TERM under ASan
    (asan.bats). The other untested areas listed above have their own items or tests now.
- [x] **Completion option lists are not checked against the option table.** (p3) [test] (added 2026-12-04) (done 2026-12-05 01:37) `completions/_glava:85-104`, `glava.fish:47-66`, `glava.bash:96`
    zsh, fish and bash's fallback list options by hand; they match today, but only --help and the man page are compared
    with p_opts. A completion.bats test grepping each `--list=options` name in all three needs no shell installed.
    1.16.4: completion.bats compares --list=options with all three scripts, both ways, reading the files (no shell needed).
- [x] **setidle's docs omit what wakes it.** (p3) [docs] (added 2026-12-04) (done 2026-12-05 01:09) `docs/glava.1:355`
    Says redraws happen only on resize, move or expose; the code also redraws on --pipe input and wallpaper changes, and
    time-driven animation freezes meanwhile (see the time uniform item).

    1.16.3: the man page lists wallpaper changes and --pipe input, and says time-driven animation stands still.
- [x] **-d's man page has the presets' order backwards.** (p2) [docs] (added 2026-12-05) (done 2026-12-05 02:32) `docs/glava.1:64-73`, `render.c:1506`, `:1551`
    rc.glsl runs first and env_<WM>.glsl after it, so the presets override rc.glsl (only -r wins), not the other way
    round. Fix the page, or load the presets first. (review 2026-12-05)
    1.16.6: the page now says the presets run after rc.glsl and override its setxwintype/setclickthrough/setdecorated, only their addxwinstate counts, and -r wins. Load order unchanged.
- [x] **Shader config comments are stale.** (p3) [docs] (added 2026-12-05) (done 2026-12-05 03:32) `shaders/glava/*.glsl`, `rc.glsl:188-190`, `:260-263`
    circle.glsl/radial.glsl say C_SMOOTH and alias factors need xroot (they work in every mode); bars.glsl defines
    an unused C_LINE and BAR_OUTLINE_WIDTH (also radial) is not in PX(), so it ignores setreference; rc.glsl calls
    setsource a sink (it is a source) and says setsamplerate does nothing with fifo (fifo.c uses it). graph.glsl's
    "requires xroot or none" unverified. (review 2026-12-05)
    1.16.7: circle/radial no longer say xroot; bars' unused C_LINE is gone and BAR_OUTLINE_WIDTH says why it is not PX(); rc.glsl's setsource and setsamplerate comments describe what they do. graph's ANTI_ALIAS note kept (needs a compositor to check).
- [x] **README contradicts the code.** (p3) [docs] (added 2026-12-05) (done 2026-12-05 03:35) `README.md`
    Refers to an image that is not there; says FFT runs on the CPU (setaccelfft true is the default); calls copying
    single files "not advised" (docs/configuration.md says a lone rc.glsl works); points at shaders/env_*.glsl; uses
    `meson build` instead of `meson setup`. (review 2026-12-05)
    1.16.7: no missing image, meson setup, OpenGL 3.3 (the GPU FFT note was wrong: GLFFT is not linked, see its item), a lone rc.glsl is fine, shaders/glava/env_*.glsl. The CPU FFT note is right and stays.
- [x] **GLFFT is built but never linked.** (p3) [chore] (added 2026-12-05) (done 2026-12-05 05:36) `meson.build:100`, `glfft/`
    meson builds glfft as a static library that nothing links (no glava code calls it); the FFT runs on the CPU
    (transform_fft), with gravity and averaging on the GPU when setaccelfft is on. Either drop it from the build
    (and the README's license section and CLAUDE.md's GL 4.3 note), or wire it in for a GPU FFT.
    1.19.0: dropped (decided 2026-12-05): glfft/, its compute shaders in shaders/glava/util/fft_*.glsl (never included), the C++ language from meson, CXX from CI, the README license paragraph and CLAUDE.md's notes. The FFT stays on the CPU.
- [x] **Pixel tests pass on a dark screenshot, and time screenshots with fixed sleeps.** (p2) [test] (added 2026-12-05) (done 2026-12-05 03:17) `tests/render.bats:239`, `:351`, `:367`, `:209`, `:328`, ...
    Tests asserting "nothing lit" also pass when glava never drew; screenshots and signals wait fixed seconds on
    loaded runners. Add a positive control in each run, and wait for --print-window's id (bounded) instead of
    sleeping. (review 2026-12-05)
    1.16.7: screenshots follow glava's frame reports (tests/shoot.bash: wait_frames, wait_log; bounded), which are also the positive control; the --pipe writes, the reload and the idle captures are sequenced on them instead of fixed sleeps.
- [x] **Shader branches behind #if are never compiled by a test.** (p3) [test] (added 2026-12-05) (done 2026-12-05 05:24) `shaders/glava/`
    DIRECTION, FLIP, MIRROR_YX, C_FILL, ANTI_ALIAS, JOIN_CHANNELS, DISABLE_MONO, and setaccelfft false,
    setinterpolate true, setsmoothpass false. A `--check -m M -D X=1` matrix is cheap. Also untested: --pipe=NAME:TYPE
    with non-vec4 types, setopacity xroot. (review 2026-12-05)

    1.18.0: render.bats compiles every module with each #if setting turned from its default (-D), and each with setaccelfft false / setinterpolate true / setsmoothpass false and setopacity none / setmirror true / setchannel mono, all on one Xvfb (about 6 s). A broken FLIP branch fails it. Not covered: --pipe=NAME:TYPE for non-vec4 types, setopacity xroot.
- [x] **Stale docs from the rescan.** (p3) [docs] (added 2026-12-08) (done 2026-12-08 23:41) 2026-12-08 rescan
    configuration.md's `#define COLOR @fg:#3C3CA8` example "in bars.glsl" (now palette_color and PALETTE @fg/@fg2).
    README: `sudo ldconfig` (libglava is private since 1.19) and a "configuration tool" that is gone.
    CONTRIBUTING.md names upstream's reviewers and none of just test, lint, test-asan. glava.1: the pipe commands
    refused also include `image`; the `reload` event is sent after a reload, also for #reload, not when SIGUSR1
    begins one. cli_info: setsamplesize is bytes of s16 stereo (1024 = 256 frames) and applies to the FIFO too;
    nativeonly skips the shader stage, not "the following requests". Justfile:1 "Three build directories" lists
    four; meson_options.txt "reproducable".

## 5. Other forks (reference)

- [x] **Compare with the GitLab maintenance fork.** (p3) [chore] (done 2026-12-04 22:33) gitlab.com/wild-turtles-publicly-release/glava/glava
    Inactive since 2021-12-10; merged upstream PRs #143, #185, #202 (without original authorship, see upstream #218).
    Cherry-pick from the original PR branches instead, so authors are kept.
    Compared 2026-12-04: its 5 commits on upstream add nothing this fork lacks. #143 (skip glTextureBarrierNV when
    missing): render.c already prefers core glTextureBarrier, falls back to NV, and warns. #185: glava.h already has
    `extern` on glava_abort/glava_return; its GLFFT includes are moot (GCC 15 and Clang build clean). #202: superseded
    by the 1.12.0 meson rewrite.

- Reference only (2026-12-08): GlavaSharp (Neo-vortex, a C#/Rust rewrite, upstream #265); Krzysztofci/bing-glava-suite
  (a Python GUI and multi-instance manager driving GLava, its roadmap asks for a `glava-ctl`, see section 6).

## Completed

### 8. Help format (2026-12-12) (completed 2026-12-12)

- [x] **Help and completion in help-format v1, with its completion data.** (p2) [feature] (added 2026-12-12) (done 2026-12-12 06:46)
  `glava`: the "--help format" and its "Completion data" rule in `~/.claude/CLAUDE.md` (settled with
  the musicman and fzf-tab sessions, 2026-12-11/12; fzf-tab's list and previews read it):
  - `--help`, `SUB --help`, `-h` and `help SUB` the same text: line 1 `NAME [SUB] - summary` (at most
    70 characters, no final period), then Usage, Description, Commands, Arguments, Switches,
    Environment, Files, Examples, See also; colored when it can be (CLICOLOR_FORCE, NO_COLOR),
    width from FZF_PREVIEW_COLUMNS/COLUMNS, under 300 ms (timed in the tests), no side effects.
  - A man page and zsh and bash completions from the same spec as the help; a test fails when one
    is missing or out of date.
  - Every completion item has a description and something to preview: subcommands their line-1
    summary and help, switches their Switches entry, literal values (modes, names, fields) a
    one-line summary and a `glava help TOPIC` page (help-format v1: Usage, Description, Examples;
    an unknown topic exits non-zero). Subcommands and switches in separate completion groups.
  - Fields, where there are any: `FIELD:VALUE` filters (`~FIELD:VALUE` excludes), `FIELD=VALUE`,
    `FIELD=+VALUE`, `FIELD=-VALUE` assign.
  - Examples: 2 to 5 whole commands starting with the tool's name, copyable as typed, each with
    its explanation at indent 6; fzf-tab's examples group offers them as completions.
  - A fork of jarcode-foss/glava: upstream's own --help layout and completion stay as upstream has them
    where reformatting them would only make merges harder; the fork's own commands and switches
    follow the format in full, and the zsh completion data (descriptions, groups, values) is
    brought in line for every command, in files the fork owns.
  When it lands, `~/.shell`'s `ftb_help_preview_commands` (zsh/plugin-configs/fzf-tab.zsh) gets
  `glava`, so fzf-tab previews their help.

### 6. Driving GLava from another program (completed 2026-12-10)

What backdrop (github.com/njhoffman/backdrop, `src/visualizer/GlavaVisualizer.js`, `VisualizerManager.js`) works
around today, and what would let it drive GLava as one layer of several (up to four instances per monitor between the
wallpaper and the windows, colors changed live from a menu). Checked against this tree 2026-12-04.

- [x] **--pipe leaves lines that arrive together unread.** (p1) [bug] (done 2026-12-04 21:31) `glava/render.c:1862` mixes `select()` on the fd with stdio
    Each frame `select()` on `STDIN_FILENO` decides whether to read, then `getchar()` reads from stdio's buffer. Lines
    written together land in that buffer at once: after the first is parsed, the fd has nothing new, `select()` says so,
    and the rest wait in the buffer until more data arrives, or forever. Lines sent before GLava's first frame are the
    same. backdrop writes one line per 100 ms (`PIPE_GAP_MS`) and sends its first colors again once the window is up.
    Fix: read the fd non-blocking with `read()` into an own line buffer and parse every complete line each frame (the
    last value per name wins), or drain stdio until it is empty. Add a bats test piping two lines in one write.
    Fixed: own `read()` buffer, every complete line parsed each frame; values kept per binding and uploaded
    to every stage (only the first stage got them before); a line over 127 characters is reported (tests/render.bats).
- [x] **--pipe binds names by prefix.** (p2) [bug] (done 2026-12-04 21:33) `glava/render.c` matches with `strncmp(bd->name, name, name_len)`
    `fg = ...` selects the first binding that starts with `fg`, so with `--pipe=fg2:vec4 --pipe=fg:vec4` (in that order)
    `fg` sets `fg2`. Compare the whole name (`strlen(bd->name) == name_len`). Also, a 128-byte line buffer cuts a longer
    line without saying so.
    Fixed: whole-name match; a value-only line goes to `_` as documented (it set the first binding). The long-line
    warning came with the read rewrite.
- [x] **A check mode: compile and exit.** (p2) [feature] (done 2026-12-04 21:43) report a bad module, define or shader without opening a window for long
    GLava reports a bad raw define or shader only by exiting with code 1 (backdrop's `check.js` starts every instance of
    every preset as a 1x1 window for a while and counts early exits). `--check` (or `--dry-run`): resolve the config,
    preprocess and compile every shader of the module with the given requests and defines on an offscreen context, print
    each error with its file and line, and exit 0 or 1. Pairs with the machine-readable errors below.
    1.13.0: `--check` (offscreen window, no WM wait, no audio); every failing stage is reported, then the count.
- [x] **Errors and state as machine-readable lines.** (p3) [feature] (added 2026-12-04) (done 2026-12-05 07:35) callers scrape stderr
    `--log-format=json` (or a `GLAVA_STATUS_FD`): one JSON object per event: `ready` (window id, geometry, once mapped
    and stacked), `error` (kind, file, line, message), `audio` (source opened, lost), `exit`. backdrop keeps the last
    20 output lines for its log and guesses from exit codes.
    1.22.0: --status-fd=N (decided 2026-12-05 over --log-format=json): JSON lines ready (window, x, y, width, height; again after a reload), error (kind shader/config, file, line, message: stage and include files by full path, a #request's line), audio (opened/waiting, backend, source, reason), reload, exit (status). A gone reader stops the events, not glava. glava/status.c, tests/status_test.c.
- [x] **Say when the window is up, and its id.** (p2) [feature] (done 2026-12-04 21:56) callers find the window by title and race GLava's own restack
    backdrop sets a unique title, searches for it with xdotool (`WINDOW_ATTEMPTS` x 100 ms), then waits `SETTLE_MS`
    because GLava lowers itself after mapping, later than the window can be found ("X restack failed: Bad window" when
    it restarts meanwhile). Print the window id on stdout once the window is mapped and GLava has finished stacking
    (`--print-window`), and a request to leave stacking to the caller (`setxwintype` without the `!-` lowering).
    1.14.0: `--print-window` prints `0x...` once the window is viewable (after GLava's map-time lowering);
    `setxwintype "!"` already leaves stacking to the caller (unmanaged, never raised or lowered), now documented.
- [x] **--define on the command line, per module.** (p2) [feature] (done 2026-12-04 22:05) see 3. `--define`; what backdrop needs from it
    backdrop builds a config root per instance: every installed shader file symlinked, the module's settings file
    copied with its `#define` lines replaced (`applyDefines`), and `XDG_CONFIG_HOME` pointed there, which also moves
    PulseAudio's cookie (backdrop sets `PULSE_COOKIE` back). `--define NAME=VALUE` (repeatable, scoped to the module's
    settings, overriding its `#define`) and `--config-dir DIR` (instead of `XDG_CONFIG_HOME`) would remove both.
    1.14.0: `-D/--define NAME=VALUE` and `--config-dir DIR` (shader lookup, `--copy-config`, `--list`).
- [x] **Change settings without a restart.** (p2) [feature] (added 2026-12-04) (done 2026-12-05 08:06) every change is a restart and a second of nothing
    GLava reads its settings when it starts, so backdrop restarts an instance for any change but opacity (set on the
    X window) and piped colors: about a second blank, longer on a busy machine. Live paths, cheapest first: let modules
    take their numeric options (amplify, bar width, gap, radius) as piped uniforms with their `#define` as the default
    (the upstream `shaders-accept-stdin-if-available` branch does this for colors, see 3.); `setgeometry` over the pipe
    (move and resize the window); reload the module's shaders on SIGHUP or a pipe command, keeping the window and audio.
    1.19.0: the first path is done (the modules' numeric settings are pipeable, `--pipe=amplify:float`).
    1.23.0 (decided 2026-12-05: commands as `#` lines on the --pipe input, both paths): `#request NAME ARGS` applies
    the live requests (setgeometry moves/resizes), kept across reloads like -r. Next: `#define`, `#reload` and a soft
    reload that keeps the window, GL context and audio. A SIGUSR1 reload takes 60-90 ms (Xvfb): the second of
    nothing is backdrop restarting the process.
    1.23.0: `#define NAME VALUE` (kept like -D, for the next reload) and `#reload`; every reload is soft when the
    window settings match (rd_new's reuse compares a record of them; the old renderer frees its GL objects, not the
    context) and keeps the audio thread when its settings match. Xvfb: 57-60 ms to ready; RSS flat over 40 reloads.
- [x] **A piped binding starts at its default, not 0.** (p3) [feature] (added 2026-12-05) (done 2026-12-05 07:03) `glsl_ext.c` (BIND state)
    `--pipe=amplify:float` reads 0 until the first value arrives, so a driver that pipes a setting must write it at
    once or the module draws nothing (colors start transparent black). The default is a GLSL expression, often
    per pixel (`mix(..., d / GRADIENT)`), so glava cannot compute it: the shader would choose, e.g. `(_SET_amplify ?
    _IN_amplify : (default))` with a flag uniform set on the first value, which means emitting the default through
    the normal parse and closing the brace after it. Decide whether it is worth that over documenting the rule.
    1.21.0: glsl_ext emits (_SET_name ? _IN_name : (default)), the default parsed again as GLSL; render.c declares uniform bool _SET_name and sets it with each upload of the value (so a reload's restored values set it too).
- [x] **Pick a channel.** (p2) [feature] (done 2026-12-04 21:40) modules read both channels; one speaker needs a remap source today
    For a visualizer that follows one speaker (left half and right half of the screen), backdrop creates a PulseAudio
    remap source per channel (`src/visualizer/channels.js`), mono from one channel of the monitor; through PipeWire's
    pulse server a stereo remap copying one channel to both sides left the other silent. A request
    `setchannel left|right|mono|both` applied to the captured buffers would drop the remap sources.
    1.13.0: `setchannel` remaps the captured buffers in the main loop (before idle detection); modules keep their
    stereo layout, unlike `setmirror`.
- [x] **Capture latency as a request.** (p3) [feature] (done 2026-12-04 22:09) GLava's small fragment size shrinks the sound server's quantum
    backdrop sets `PULSE_LATENCY_MSEC` because GLava's capture asks for a fragment so small that PipeWire lowers the
    graph's quantum for every stream. A `setlatency <ms>` request (pa_buffer_attr fragsize) with a sane default.
    1.14.0: `setlatency MS` (0 to 2000) sets fragsize; the default stays 0 (one read, 128 frames) so update timing
    does not change unasked; 20-30 recommended for PipeWire (verified: node.latency 128/22050 -> 661/22050).
- [x] **Sizes that follow the window's height.** (p3) [feature] (done 2026-12-04 22:52) one config, monitors of several heights
    backdrop rewrites size defines as `(4.0 * float(screen.y) / 1080.0)` so a bar width looks the same on a 1080p and
    a 1440p monitor (`scaledDefines`). A `setreference <height>` request (or a `REF_HEIGHT` define every module scales
    its pixel sizes by) would make it the modules' own behavior.
    1.16.0: `setreference HEIGHT` (default 0) and a `PX(v)` macro in the shader header; backdrop's SCALED_DEFINES
    list is written as PX() in each module's settings. backdrop can drop scaledDefines for GLava >= 1.16.0.
- [x] **Colors that change in the shader.** (p2) [feature] (added 2026-12-04) (done 2026-12-05 08:31) palettes beyond two piped colors, without a writer
    backdrop turns a palette's hue every 250 ms by writing new colors to the pipe (`palette.source: cycle`), and can
    give bars a gradient of two colors only. With the `time` uniform working (2. time uniform), modules could take:
    gradients of more stops (`#define COLORS` as a list, or a 1D texture from a file); hue rotation with a period;
    drifting between random colors; colors keyed to frequency (low to high across the bars) or loudness; a slow pulse
    on beats. Each as defines with sane defaults, so a caller picks a look without streaming values. The backdrop
    visualizer menu wants many more color choices (2026-12-04).
    1.24.0 (decided 2026-12-05: a shared GLSL include): util/palette.glsl, COLOR_MODE HEIGHT/SPECTRUM/LEVEL/CYCLE/HUE,
    PALETTE of 1-8 stops, PALETTE_PERIOD; bars, radial, graph (gradients), wave and circle (one color). Defaults
    unchanged. Left as their own items: drifting between random colors, and the beat pulse (needs BASS/BEAT).
- [x] **Colors that drift between random colors.** (p3) [feature] (added 2026-12-05) (done 2026-12-08 17:22) the last look from "Colors that change in the shader"
    A COLOR_MODE that eases from one random color to the next every PALETTE_PERIOD (a hash of floor(time / period)
    as the seed), optionally picking only among the PALETTE stops. Small, in util/palette.glsl.
    Done (decided 2026-12-08: vivid random hues by default, DRIFT_STOPS 1 for the stops): COLOR_MODE DRIFT eases
    (smoothstep) to a new color each PALETTE_PERIOD; hues step about a golden-ratio turn plus a hashed jitter at
    75% saturation; DRIFT_STOPS 1 shuffles the stops once a round (each once, never twice in a row across rounds).
    Seeded by the period number on the cycles/timecycle clock, so it survives reloads and time wrapping.
- [x] **Loudness that adapts.** (p3) [feature] (added 2026-12-04) (done 2026-12-08 17:34) a quiet track barely moves, a loud one clips
    `amplify` is a fixed gain per module. An automatic gain (a slow-moving peak follower with attack and release
    defines, off by default) would keep the bars in range across tracks and sources (the relay, a quiet stream).
    Done (decided 2026-12-08: a C request rather than per-module defines): `setautogain LEVEL` (0 off, the target
    peak), `setautogainattack`/`setautogainrelease` seconds, all live on the pipe. glava/autogain.c follows the
    buffer peak and scales lb/rb after idle detection, gain 0.05-20, held below -60 dBFS; tests/autogain_test.c and
    a render test reading the audio texture. Live pipe requests now get the kept requests' range checks too (the first
    live requests with limits: a live request is kept, and a reload's handler would end glava on a bad value).
- [x] **Keep other pipe requests for the next reload.** (p2) [feature] (added 2026-12-08) (done 2026-12-08 12:09) `#request mod radial` is refused on the pipe
    `--pipe` takes only the live requests (setgeometry, setbg, ...); any other `#request` is refused with "a reload
    applies it", but nothing sent over the pipe can make a reload apply it. Keep a valid non-live request in
    `rd_overrides` (as `-r` is kept), so `#request mod radial` then `#reload` switches the module in the same window
    (and a window-defining one, such as setopacity, takes the full reload). backdrop's soft-reload item waits on
    this to switch modules without a restart (its TODO, 2026-12-08). Validate the name against the request table
    when it arrives, so a typo still warns at once.
    1.26.0: rd_new records each request's name and format (literals); a non-live `#request` is checked (argument
    count and types, setopacity's modes) and kept in rd_overrides; render.bats switches mod over the pipe.
- [x] **Bass and beat as uniforms.** (p3) [feature] (added 2026-12-04) (done 2026-12-08 14:34) shaders cannot react to the beat
    Expose smoothed band energies (`uniform float BASS, MID, HIGH`) and a beat onset (`uniform float BEAT`, decaying
    from 1) computed once from the FFT, so modules can pulse their size, glow or color with the music. Cheap ideas
    to build on it: a radial that breathes with the bass, bars that flash on onsets.
    Then a palette COLOR_MODE that brightens on beats (util/palette.glsl, from "Colors that change in the shader").
    1.27.0: glava/bands.c (1024-point FFT of the newest samples, 20-250/250-2000/2000-16000 Hz, each over a 4 s peak
    follower with a floor; onsets when the bass rises past 1.4x its 1 s average, at most every 0.2 s), only when a
    stage binds one; BEAT_FLASH (an amount over every COLOR_MODE rather than a mode of its own) and radial's
    BASS_PULSE, both 0 by default. tests/bands_test.c, and render.bats reads a tone's band as a pixel.
- [x] **The FFT recomputes its window every frame.** (p3) [perf] (added 2026-12-08) (done 2026-12-08 18:54) a cosine per sample per frame
    transform_fft multiplies by window(i, sz), a double cos() per sample, on both channels each frame (8192 at the
    default buffer); transform_avg's window_frame does the same inside its loop. Precompute both tables once per
    size (they depend only on sz and avg_frames). perf on the GTX 960: transform_fft is 19% of an active
    instance's CPU; check how much of that the cosines are, and compare with setaccelfft.
    Done: the Hamming window (transform_fft), the frame weights (transform_average) and the bands' Hann window are
    tables computed once per size, as doubles (floats for the bands) so every product is what it was. GTX 960, bars
    400x400 at 60 FPS fed a FIFO tone, 20 s each: 10.05% of a core before (3 runs), 8.59% after (4 runs), 14.5%
    less; perf: __cos_fma 14% of samples before, 0 after. setaccelfft (default true) only moves gravity and
    averaging to the GPU, the FFT stays on the CPU (the man page and --help said otherwise; fixed). What is left
    of the FFT's cost is the butterflies (20% of samples).
- [x] **No window under Xvfb.** (p3) [test] (done 2026-12-04 19:40) backdrop's integration tests use a stand-in window for GLava
    GLava opens no window under Xvfb (no GLX visual it accepts with llvmpipe), so backdrop's stacking test runs a
    fake visualizer. Find what it asks for (the RGBA visual for native transparency, see 2. Segfault when no usable
    GLX visual) and accept a plain visual when transparency is unavailable, with a warning, so it runs headless in
    tests. Related to 1. Render test fails on NVIDIA.
    Fixed in 1.10.0, for other reasons than guessed: glava waited forever for an EWMH window manager
    (`xwin_wait_for_wm`, now bounded by `GLAVA_WM_WAIT`, default 5 s), then died on BadAtom setting `_NET_WM_ICON`
    (looked up only-if-exists, which no WM had created). With llvmpipe it renders under Xvfb: run it with
    `GLAVA_WM_WAIT=0`. `tests/render.bats` runs that way.
- [x] **--print-window's stdout carries other lines.** (p2) [bug] (done 2026-12-04 23:51) `glava-cli/cli.c:9`, `:13`; `render.c:2598`; `glava.c:679`, `:695`
    The man page promises the id "once, as its first line", but `-v` puts "Using backend" and "Loading module" first, the
    shipped rc.glsl's `setprintframes true` adds "FPS: ..." every second, pulse init errors and the signal handlers'
    messages go to stdout, and a SIGUSR1 reload prints a second id (`window_printed` is reset after `instantiate:`).
    With `--print-window` keep stdout to machine lines (`window 0x...` on every creation) and everything else on stderr,
    and document the reprint. Reproduced under Xvfb.
    1.16.2: with --print-window the ids get a dup of stdout and fd 1 points at stderr, so every other stdout writer
    lands there; the id format stays bare `0x...` (backdrop parses it); the reprint after a reload is documented.
- [x] **--check output for a caller.** (p3) [feature] (added 2026-12-04) (done 2026-12-05 07:10) what backdrop would parse
    Under Xvfb/llvmpipe every `--check` prints "WARNING: no GLX swap control extension" (the offscreen context never
    swaps: skip the swap interval there). Link failures say "Shader linking failed for program N" without the stage
    file. A `--define` that matches nothing only warns and `--check` exits 0, though this section's check item lists a
    bad define among what it should report: a `--check --strict` failing on it would let backdrop drop its 1x1 probe.

    1.22.0: --strict (with --check) exits 2 on a --define that matches nothing; link failures name the stage file (or the background overlay); an offscreen window sets no swap interval, so --check under Xvfb prints no swap-control warning.
- [x] **A soft reload while idle never says `idle off`.** (p2) [bug] (added 2026-12-10) (done 2026-12-10 15:10)
    The new renderer starts with `idle = false` and `last_sound` reset (`glava/glava.c`, `rd_new`), and no event
    says so: when sound returns within `setidle` seconds of the reload no `off` is ever sent, so backdrop keeps the
    window at opacity 0; without sound a second `on` comes. Carry both over a reload (and `reload_kept`), or send
    `off`. Test in `render.bats`.
    Done (1.49.0): a reload carries over the idle state and how long it had been silent (the reload's own time
    does not count), so the events pair up.
- [x] **Match `reload` events to the reloads asked for.** (p2) [feature] (added 2026-12-10) (done 2026-12-10 15:10)
    Several `#reload`s in one frame become one reload and one event, so a caller counting them falls one behind and
    takes a later `reload_failed` for the wrong settings. Accept `#reload ID` and give the last ID in `reload` and
    `reload_failed`.
    Done (1.49.0): `#reload ID` (up to 64 letters, digits and `._:-`) comes back as `"id"` in both events; a plain
    reload's have none. Several at once give the last ID.
- [x] **`#request NAME TRUE` on the pipe breaks every later reload.** (p3) [bug] (added 2026-12-10) (done 2026-12-10 15:10)
    The pipe's bool takes TRUE and True (`glava/render.c`), the config parser does not (`glava/glsl_ext.c`), and the
    kept raw text is a parse error at the next reload. One parser for both, or keep the normalized form.
    Done (1.49.0): both use one parser (`ext_parse_bool`), so rc.glsl and `-r` take TRUE and True too.
- [x] **Error line numbers drift after an unpiped `@name:default`.** (p3) [bug] (added 2026-12-10) (done 2026-12-10 15:10)
    In a file with one at the end of a line the newline is counted twice (`glava/glsl_ext.c`, BIND emit: the unbound
    branch lacks the piped ones' `if (at == '\n') --line`).
    Done (1.49.0): the newline that ended the binding is counted once.
- [x] **A module binding `audio_r` before `audio_l` shows the left channel on the right.** (p3) [bug] (added 2026-12-10) (done 2026-12-10 15:10)
    The averaging pass (`glava/render.c`, `c_off = offset + 1 + t`) binds the left's history over the right's unit
    2, already set for the stage. Bind the averaging inputs clear of the audio units.
    Done (1.49.0): the averaging frames have texture units of their own (3 to 18).
- [x] **A bare `--pipe` warns that it is unused.** (p3) [bug] (added 2026-12-10) (done 2026-12-10 15:10)
    At start and on each reload: `--pipe=(default): no shader stage reads @_`, with a `pipe` event, though it opens
    the pipe for commands alone. Skip the default binding there.
    Done (1.49.0): the default binding no longer warns.
- [x] **The pipe accepts `nan` and `inf`.** (p3) [bug] (added 2026-12-10) (done 2026-12-10 15:10)
    `pipe_parse_floats` and the `f` requests (`setgravitystep nan`, `timecycle inf`) take them, and they stay over
    reloads. Require `isfinite`.
    Done (1.49.0): both are refused, in values and in requests.
- [x] **Let a pipe line be longer than 127 characters.** (p3) [feature] (added 2026-12-10) (done 2026-12-10 15:10)
    `stdin_buf_store[128]`: backdrop restarts GLava for a longer one (a raw COLOR expression). 1024 or more.
    Done (1.49.0): up to 4095 characters, also in a binding's default (255 before).
- [x] **`#undef NAME` on the pipe.** (p3) [feature] (added 2026-12-10) (done 2026-12-10 15:10)
    Overrides can be replaced but never dropped, so after `#request mod` each define only the old module had warns
    on every reload for the life of the process. `#undef NAME` goes back to `-D` or the module's own value.
    Done (1.49.0): from the next reload on; a reload that fails takes it back, like a `#define`.
- [x] **A bounded pipe fuzz in `tests/asan.bats`.** (p3) [test] (added 2026-12-10) (done 2026-12-10 15:10)
    Two 45 s runs of random pipe lines and reloads against an ASan build found nothing; a seeded 15-20 s version
    keeps it so.
    Done (1.49.0): `tests/pipe_fuzz.py`, 18 s and about 100 reloads; GLAVA_FUZZ_SEED for other lines.

### 7. Gallery: color styles, demo mode, preset editor (completed 2026-12-10)

Asked for 2026-12-10, in three releases. Decided then: the demo's text is a Python/GTK overlay that drives glava; the
user's presets, styles and ratings are in `~/.config/glava/gallery`; styles are shared by every preset.

- [x] **Color styles and ratings in the fzf list.** (p2) [feature] (added 2026-12-10) (done 2026-12-10 11:16) 1.47.0
- [x] **Demo mode.** (p2) [feature] (added 2026-12-10) (done 2026-12-10 11:48) an overlay with the preset's name and rating, and keys
    Name top right; `?` keys; `i` preset details; `I` FPS, then resource use, then hidden; `e` editor; arrows or h/l
    previous and next preset, with shift (H/L) style; 1 to 3 and 0 rate; `s`/`r` save and reset a changed preset; a key to
    cycle styles too (`c`) or only the best one; a key for sample or live audio (`a`); space pauses. Next preset every 20 s;
    the fzf list follows it, picking one there leaves demo mode, and a key there returns to it.
    Needs key and FPS events on `--status-fd`.
- [x] **Preset editor.** (p2) [feature] (added 2026-12-10) (done 2026-12-10 11:48) rofi menus over every setting of a preset and style, with what it does
    and takes (rofi's `-preview-cmd`); saving over the preset (the default) or under a new name.

### 7. 2026-12-09 rescan (completed 2026-12-09)

- [x] **PulseAudio: the default source aborts when no server is up yet.** (p1) [bug] (added 2026-12-09) (done 2026-12-09 13:32)
    `pulse_input.c:50-78`: with no source named, `init()` connects without `PA_CONTEXT_NOFAIL` and aborts on
    `PA_CONTEXT_FAILED`, so glava started before pipewire-pulse (autostart, the systemd unit) exits at once; a named
    source waits as intended. `auto` also resolves `<default sink>.monitor` once at startup and never follows a sink
    change (headphones in: silence), and `pa_mainloop_iterate`'s result is read inverted (`:89`, 0 is normal). Record
    from `@DEFAULT_MONITOR@` when no source is named and drop the init query: all three go.
    Done: init asks nothing; the capture thread, which waits for a server, finds the default sink's monitor, and a
    server-event subscription moves the stream when the default sink changes and the server left it (PulseAudio
    moves it itself). An explicit monitor name rather than @DEFAULT_MONITOR@, which works on both servers.
- [x] **OBS: a second GLava source breaks the first.** (p1) [bug] (added 2026-12-09) (done 2026-12-09 13:36) `glava-obs/entry.c:110-114`:
    `handle`, `work_tid` and glava.c's `live_audio`/`pending` are process-wide: B's thread overwrites `work_tid`, so an
    error in A reaches `builtin_abort` (OBS exits), and removing A terminates B. Refuse a second source with a `blog`
    message until the state is per-source. Same file: a new source is 0x0 (no `.get_defaults`, `:336`), and `gs_tex`
    is cleared after leaving the graphics lock (`:219`), so `video_render` can draw a freed texture.
    Done: create refuses a second source (logged); defaults of 512x256 and sizes of at least 1; the texture is cleared
    and resized inside the graphics section. Per-source state would lift the limit, but glava.c's globals (the
    handle, the audio thread, the abort hooks) would have to move into the handle first.
- [x] **`setbufscale` above 1 with `setaccelfft false` alternates spectrum and wave.** (p2) [bug] (added 2026-12-09) (done 2026-12-09 13:38)
    `render.c:3554-3583`: the scaled buffer is rebuilt from the raw samples every frame, but the CPU FFT runs only on
    frames with new audio, so frames between audio updates upload the waveform. Scale only when modified.
- [x] **xroot: MIT-SHM errors are not trapped.** (p2) [bug] (added 2026-12-09) (done 2026-12-09 13:39) `xwin.c:640-657`: `XShmAttach` fails with
    BadAccess over SSH forwarding or across IPC namespaces (Xvfb in Docker), and Xlib's default handler exits glava.
    Trap it and fall back to `XGetImage`.
- [x] **Completions: `--stdin TYPE` and zsh's exclusions.** (p2) [bug] (added 2026-12-09) (done 2026-12-09 13:41) `-i`/`--stdin` takes its value
    attached only, but bash (`glava.bash:96`) and fish (`glava.fish:90`) offer types as the next word. zsh's
    `'(- *)'` on `-C`, `--list` and `--help` hides options they use (`--config-dir`, `-m`, `-v`, `--color`).
- [x] **Request ranges: `setframerate`, `setidle`.** (p3) [bug] (added 2026-12-09) (done 2026-12-09 13:42) `render.c:1821`, `:1847`, `:2941`:
    negative or non-finite values pass both the rc and the live handlers; check them as autogain's are.
- [x] **Small robustness gaps.** (p3) [bug] (added 2026-12-09) (done 2026-12-09 13:43) `status.c:56-62` cuts a line mid UTF-8 character at its
    limit (strict JSON readers reject it: back up to a lead byte); `glsl_version.c:52` overflows on a huge `#version`;
    `xwin_should_render` dereferences a failed `XOpenDisplay` (`xwin.c:452`); `glXGetFBConfigAttrib` results unchecked
    (`glx_wcb.c:409`); pulse prints a NULL source when the server has no sinks (`pulse_input.c:325`).
    Done; the pulse one went with the default-source rework (it names the device the stream got).
- [x] **CI: pacman has no retries.** (p3) [chore] (added 2026-12-09) (done 2026-12-09 13:43) Arch's `pacman -Syu` (`ci.yml:43`, `tools/ci.sh:78`,
    `:180`) fails a run on a mirror hiccup, as apt did before 928dfb8; give it the same backoff.
- [x] **halo: a bench baseline, and sizes for small windows.** (p3) [perf] (added 2026-12-09) (done 2026-12-09 18:48) halo has no baseline in
    `bench/baselines/`, so `bench-compare` cannot see a regression; its ring (radius 128 plus a 170 px rise) leaves
    windows under about 600 px: a radius as a fraction of the window, or a preset `setreference`, for docks.
    Done: `FIT` (default 1) scales the ring and the rise into a window too small for them, by one factor;
    `--baseline-add` put halo (411 fps, p50 2.04 ms at 800x600) and vu (1484 fps) into the GTX 960 baseline
    without re-measuring the others. An A/B against v1.40.0 (two interleaved rounds) matched within 2%.
- [x] **bench: compare flags CPU that only follows the frame rate.** (p3) [test] (added 2026-12-09) (done 2026-12-09 21:06) `cpu_pct` is CPU
    time per wall second, and with the frame limiter off it rises with fps: wave is flagged at +33% CPU while its CPU
    per frame fell (0.45 to 0.42 ms). Compare CPU per frame (`cpu_pct / fps`), or show both.
    Done: `compare` judges `cpu_ms`, CPU per frame derived from both, so old records have it; `cpu_pct` is not judged.
- [x] **halo options.** (p3) [feature] (added 2026-12-09) (done 2026-12-09 14:14) `SMOKE_SPEED` and `SMOKE_SCALE` as bindings (hard-coded now),
    `PARTICLE_SHAPE` (dots, streaks as in upstream #58's video), `RISE` inward, a ring off, and gallery presets for
    its `SPECTRUM` and `DRIFT` palettes.
    Done: SMOKE_SPEED and SMOKE_SCALE (bindings), RISE OUTWARD/INWARD, PARTICLE_SHAPE DOT/STREAK, presets halo-spectrum
    (with streaks) and halo-drift (inward); `-D RING=vec4(0.0)` already leaves the ring out, so no setting for it.
- [x] **One ring index for the circular modules.** (p3) [refactor] (added 2026-12-09) (done 2026-12-09 14:11) radial, circle and halo each fold
    an angle into the spectrum their own way (halo's broke past PI). A `util/ring.glsl` `ring_index(angle)`, and a
    pixel test per module that a low tone lights the expected side (radial and circle orient differently today).
    Done: util/ring.glsl's ring_index (the same arithmetic as the old fold for atan's angles, so nothing moved), and a
    test feeding the left channel alone pins each side: radial draws it on the left, circle and halo on the right
    (radial's INVERT 0 flips it). Left as they are: making them agree would move existing setups.
- [x] **Lint: every module setting documented and used.** (p3) [test] (added 2026-12-09) (done 2026-12-09 14:03) A test that each `#define`
    in `<module>.glsl` has a comment and appears in the module's `.frag` files, so a setting that does nothing shows.
    Done (cli.bats): every shipped setting passes today; the test also runs its check on a user module with one
    uncommented and one unread setting.
