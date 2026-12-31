# TODO

Open work for the njhoffman/glava fork of jarcode-foss/glava (upstream master `6fc0e32`, last upstream commit 2021-06-17).
`upstream #N` refers to https://github.com/jarcode-foss/glava/issues/N (issues and PRs share the numbering).
Upstream scanned 2026-12-08: 216 issues (92 open), 45 PRs (7 open), 72 forks (nothing new upstream since 2026-08).
Reviewed: 2026-12-09

## 1. Build

- [ ] **Verify swap control on Mesa.** (p3) [test] (added 2026-12-04) the v1.7.1 `glXSwapIntervalMESA` fallback is untested
    Only the `GLX_EXT_swap_control` path was exercised (NVIDIA). Check `setswap 0`/`1` on an AMD or Intel Mesa machine.
    2026-12-04: Mesa 26 llvmpipe on the NVIDIA X server (`__GLX_VENDOR_LIBRARY_NAME=mesa LIBGL_ALWAYS_SOFTWARE=1`)
    lists the swap extensions per client/server but none in the usable set (`glXQueryExtensionsString`), so glava warns
    and renders unthrottled: correct. Forcing the MESA path needs an LD_PRELOAD that wraps `dlsym` (glava dlopens
    libGL), hiding GLX_EXT_swap_control from glXQueryExtensionsString; still needs a real radeonsi/iris machine.
    2026-12-08: still blocked here (the dev machine has only the GTX 960); run `setswap 0`/`1` with `setprintframes`
    on an AMD or Intel host.
- [ ] **CI flake: a --pipe buffer test timed out under clang.** (p3) [test] (added 2026-12-09) 6f5c786's clang job:
    "--pipe #request: the buffer settings are checked against each other" hit xvfb_run's 120 s limit (5 lines, 5 s
    of sleeps); 15 runs alone in the same container passed. Watch for it; if it returns, keep glava.log and a ps of
    the sandbox when xvfb_run times out.
    2026-12-10: v1.48.0's tag run, "a failed reload puts back the window it moved", the same 120 s (gcc); 40 runs under
    load passed (here one test hung each run for its own reason: uutils' timeout, fixed). tests/bin/xvfb-run waited for its Xvfb without a limit, which may be it (not shown: 360 TERMs to an
    idle Xvfb all worked); it has one now, and a run out of time prints what was still running and glava's logs.
- [ ] **Wayland backend.** (p3) [feature] (added 2026-12-04) upstream #250, #257, #244
    Fork Teenarp2003/glava-wayland (10 commits, 2026-06) adds `glava/wayland_wcb.c` with wlr-layer-shell
    (background layer, input passthrough), plus `docs/WAYLAND.md` and a pywal contrib. Review it as the base rather than
    starting over; it also carries the two GCC build fixes above. Click-through on Wayland (#257) comes with layer-shell.
    2026-12-08: boredhero/glava-wayland (a fork of it, 2026-11) adds named Wayland outputs and KDE multi-monitor desktop
    bars (`3c3b3e5`, wayland_wcb.c), Plasma panel offsets (`7a4e47f`) and a contrib/kde manager; review its output
    selection with the base (also "Pick the monitor"). Roonil/WayVes, a Wayland visualizer, is another reference.
    2026-12-08: deferred to p3, to start later as its own planned project.

## 5. Other forks (reference)

- Reference only (2026-12-08): GlavaSharp (Neo-vortex, a C#/Rust rewrite, upstream #265); Krzysztofci/bing-glava-suite
  (a Python GUI and multi-instance manager driving GLava, its roadmap asks for a `glava-ctl`, see section 6).

## Completed

### 6. Driving GLava from another program (completed 2026-12-10)

What backdrop (github.com/njhoffman/backdrop, `src/visualizer/GlavaVisualizer.js`, `VisualizerManager.js`) works
around today, and what would let it drive GLava as one layer of several (up to four instances per monitor between the
wallpaper and the windows, colors changed live from a menu). Checked against this tree 2026-12-04.

### 7. Gallery: color styles, demo mode, preset editor (completed 2026-12-10)

Asked for 2026-12-10, in three releases. Decided then: the demo's text is a Python/GTK overlay that drives glava; the
user's presets, styles and ratings are in `~/.config/glava/gallery`; styles are shared by every preset.
