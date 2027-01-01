# TODO

Open work for the njhoffman/glava fork of jarcode-foss/glava (upstream master `6fc0e32`, last upstream commit 2021-06-17).
`upstream #N` refers to https://github.com/jarcode-foss/glava/issues/N (issues and PRs share the numbering).
Upstream scanned 2026-12-08: 216 issues (92 open), 45 PRs (7 open), 72 forks (nothing new upstream since 2026-08).
Upstream rescanned 2026-12-31: nothing new since; every issue and PR read with its comments, 70 forks (one is gone),
and copies GitHub does not list as forks (PixelMelt/glava, Neo-vortex/GlavaSharp).
Reviewed: 2026-12-31

## 1. Build

- [ ] **Verify swap control on Mesa.** (p3) [test] (added 2026-12-04) the v1.7.1 `glXSwapIntervalMESA` fallback is untested
    Only the `GLX_EXT_swap_control` path was exercised (NVIDIA). Check `setswap 0`/`1` on an AMD or Intel Mesa machine.
    2026-12-04: Mesa 26 llvmpipe on the NVIDIA X server (`__GLX_VENDOR_LIBRARY_NAME=mesa LIBGL_ALWAYS_SOFTWARE=1`)
    lists the swap extensions per client/server but none in the usable set (`glXQueryExtensionsString`), so glava warns
    and renders unthrottled: correct. Forcing the MESA path needs an LD_PRELOAD that wraps `dlsym` (glava dlopens
    libGL), hiding GLX_EXT_swap_control from glXQueryExtensionsString; still needs a real radeonsi/iris machine.
    2026-12-08: still blocked here (the dev machine has only the GTX 960); run `setswap 0`/`1` with `setprintframes`
    on an AMD or Intel host.
- [x] **CI flake: a --pipe buffer test timed out under clang.** (p3) [test] (added 2026-12-09) (done 2026-12-31 20:00) 6f5c786's clang job:
    "--pipe #request: the buffer settings are checked against each other" hit xvfb_run's 120 s limit (5 lines, 5 s
    of sleeps); 15 runs alone in the same container passed. Watch for it; if it returns, keep glava.log and a ps of
    the sandbox when xvfb_run times out.
    2026-12-10: v1.48.0's tag run, "a failed reload puts back the window it moved", the same 120 s (gcc); 40 runs under
    load passed (here one test hung each run for its own reason: uutils' timeout, fixed). tests/bin/xvfb-run waited for its Xvfb without a limit, which may be it (not shown: 360 TERMs to an
    idle Xvfb all worked); it has one now, and a run out of time prints what was still running and glava's logs.
    2026-12-31: no CI run since has hit the limit, and 186 runs of both tests in the clang container, 6 at a time, passed
    (slowest 25 s). If it returns, the output now says what hung.
- [ ] **Wayland backend.** (p3) [feature] (added 2026-12-04) upstream #250, #257, #244
    Fork Teenarp2003/glava-wayland (10 commits, 2026-06) adds `glava/wayland_wcb.c` with wlr-layer-shell
    (background layer, input passthrough), plus `docs/WAYLAND.md` and a pywal contrib. Review it as the base rather than
    starting over; it also carries the two GCC build fixes above. Click-through on Wayland (#257) comes with layer-shell.
    2026-12-08: boredhero/glava-wayland (a fork of it, 2026-11) adds named Wayland outputs and KDE multi-monitor desktop
    bars (`3c3b3e5`, wayland_wcb.c), Plasma panel offsets (`7a4e47f`) and a contrib/kde manager; review its output
    selection with the base (also "Pick the monitor"). Roonil/WayVes, a Wayland visualizer, is another reference.
    2026-12-08: deferred to p3, to start later as its own planned project.

## Audio input

- [x] **On a real PulseAudio server the capture gets about one update a second.** (p1) [bug] (added 2026-12-31) (done 2026-12-31 10:54) since 1.16.5; PipeWire is not affected
    `pulse_input.c` connects its stream with `PA_STREAM_NOFLAGS`; `pa_simple`, used until 58156a6, set
    `PA_STREAM_ADJUST_LATENCY`. Without it the server keeps the source's own latency (1.6 s seen on a null sink) and
    sends it in one block. Reproduced against a private server with noise playing: UPS 0 to 2; with the flag added, one
    update a frame. Fix: the flag (with `PA_STREAM_DONT_MOVE` for a named source), and a `pulse.bats` test that plays
    noise and checks the update rate: today's tests only check which source the stream is on.
- [x] **A suspended sink freezes the picture.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 15:19) `pulse_input.c` pushes silence only without a stream
    A stream that is up but delivers nothing (`pactl suspend-sink`) pushes no updates: UPS 0 (reproduced), so the bars
    stay where they were and glava then idles on that frame. Push silence after a grace period, as `fifo.c` does. With
    that in place, consider `PA_STREAM_DONT_INHIBIT_AUTO_SUSPEND`, so glava does not keep an idle sound card awake
    (not tested). Left out: a card that sleeps between songs can click on waking, and a microphone would sleep too.
- [x] **The first frames read uninitialised audio and interpolation buffers.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 13:53) `glava.c:1042`, `render.c` rd_new
    `lb`/`rb` and `interpolate_buf` come from malloc. Seen with `MALLOC_PERTURB_=90`: frame 1 reads the fill pattern
    (wave_upload, setbufscale and textures without an FFT use it), and so does the first interpolated frame. At worst a
    short glitch at start or after a full reload. Fix: calloc.
- [x] **FIFO sample formats.** (p3) [feature] (added 2026-12-31) (done 2026-12-31 16:51) `fifo.c` reads s16 stereo only
    A request for the format (s16, s24, s32, float) and channel count, for writers that cannot be set to `22050:16:2`.
- [x] **Needless work without new sound.** (p3) [perf] (added 2027-01-01) (done 2027-01-01 11:37) `pulse_input.c` entry(), `fifo.c`, `render.c` handle_audio
    The audio thread wakes about 86 times a second, idle too; a missing FIFO is opened again as often; and the smoothing
    pass is drawn again on frames with no new sound (a 144 Hz monitor).

## Windows and X11

- [x] **Window managers ignore setgeometry's position.** (p1) [bug] (added 2026-12-31) (done 2026-12-31 11:31) upstream #221; likely also #175, #168, #101, #243
    `glx_wcb.c` create_and_bind never sets WM_NORMAL_HINTS, so the WM places the window itself. Reproduced: `setgeometry
    900 500 400 300` lands at 600,312 on xfwm4 and 600,318 on kwin_x11; with `USPosition|USSize` hints at 905,529 and
    900,536 (the spot plus the frame). Set the hints before mapping and in set_geometry. Decide: only for a geometry the
    user set, not rc.glsl's default. StaticGravity may remove the frame offset (untested).
- [x] **A desktop-embedded glava takes the keyboard focus, and Alt+F4 can end it.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:31) upstream #225, #236
    No `InputHint` is ever set (`xwin.c` XSetWMHints has only the icon). Reproduced with `setfocused false`: closing the
    last other window focuses glava on xfwm4 and kwin_x11, and on xfwm4 Alt+F4 then closes it. With `input = False` it
    never got the focus. Set it for desktop-type and clickthrough windows, not where keys are used (the gallery), and
    merge it with the icon's hints, which overwrite WM_HINTS.
- [x] **GLX picks the config with the most samples, and multisampling is off.** (p2) [perf] (added 2026-12-31) (done 2026-12-31 11:31) `glx_wcb.c` pick_config, `render.c` glDisable(GL_MULTISAMPLE)
    Under Xvfb the window gets 8 samples nothing uses. PixelMelt/glava d2a5ebdbf reports Xorg GPU memory falling from
    about 2.1 GiB to 0.2 GiB on a 4K RTX 3090 (their figure). Prefer the fewest samples; then check whether the README's
    `FSAAAppControlled` workaround (upstream #165) is still needed, and run `just bench-compare`.
- [x] **glava started before the compositor stays on the wallpaper copy.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 12:24) `render.c` calls xwin_compositing once, in rd_new
    From a session's autostart glava can win the race with picom: it falls back to `xroot`, or to a black window without
    a root pixmap, until a reload. Read from the code, not reproduced. Watch the `_NET_WM_CM_S<n>` owner (XFixes selection
    events) and reload when one appears, or wait for it briefly as for the WM.
- [x] **A misspelled setxwintype or addxwinstate is accepted silently.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 11:31) `xwin.c` xwin_settype, xwin_addstate
    `--check --strict -r 'setxwintype "nosuch"'` exits 0 (reproduced); addxwinstate builds its atom the same way (read).
    Check both against the values in `cli_info.c`.
- [x] **setfullscreencheck pauses for a fullscreen window on another monitor.** (p3) [feature] (added 2026-12-31) (done 2026-12-31 15:46) `xwin.c` xwin_should_render
    It looks only at the active window's state, not at where it is. Pause only when it overlaps glava's window, or make
    that a mode. 2026-12-31: rc.glsl documents the other-monitor case as its purpose (sparing the GPU for a game), so
    `true` should keep it; a third value (`covered`: only over all of glava's window) is the way: added.
- [x] **A reload while setmonitor's monitor is away spreads the window over the whole screen.** (p2) [bug] (added 2027-01-01) (done 2027-01-01 09:28) `render.c`, rd_new's placement
    The running window stays put (window_upkeep), but the next renderer resolves against the whole X screen and moves it
    there; each reload also warns and sends `monitor missing` again. Keep the old place and the flag.
- [x] **A wallpaper change is lost while idle and hidden.** (p3) [bug] (added 2027-01-01) (done 2027-01-01 11:37) `render.c` rd_update: `bg_changed()` clears the flag
    and the setidlehide branch returns before the copy, so sound brings the old wallpaper back (setopacity "xroot" only).

## Shader preprocessor and configuration

- [x] **A `#line` in a shader that does not compile crashes glava.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:31) `render.c:751`
    `ss_lookup[ret]` takes the source number from the driver's log unchecked: `#line 1 999999` before an error
    segfaults, also in `--check` (reproduced, ASan too). The `--status-fd` path beside it has the check.
- [x] **An odd `"` in a comment drops the `#request` lines after it.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:50) `glsl_ext.c:944-978`
    `quoted` stays set past the end of the line, later requests get no arguments, and one without arguments does nothing.
    `#request setfloating true // a 24 "inch panel` hides every request below, and `--check` exits 0 (reproduced). Report
    the unterminated quote on its line, reset it per directive, and stop arguments at `//` and `/*`.
- [x] **Valid input the preprocessor refuses.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:50) `glsl_ext.c`, each reproduced
    - Two blanks after `#define` (aligned defines): "No arguments provided to #define directive!".
    - CRLF files (`mod bars\r`) and a UTF-8 BOM.
    - A comment touching a hex color: `#ff0000// see issue #12` reads `#12` as a color.
    - `#if(1)`, `#endif//x`, and a color at the start of a line: "Unexpected character".
    - `-D SZ=4` over `#define SZ 3 /* a comment on two lines */` leaves the comment's end behind: a syntax error.
- [x] **Shader error line numbers drift.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:50) `glsl_ext.c:952-984`
    Each `#request` lowers the later numbers by one (its newline is dropped), each `#define FLAG` without a value raises
    them by one. The status events' `line` is wrong too. Reproduced; the finished drift item covered only `@name:default`.
- [x] **A unit test for glsl_ext.c.** (p2) [test] (added 2026-12-31) (done 2026-12-31 11:50) the three items above are text in, text out
    A table-driven `tests/glsl_ext_test.c` (output, `#line` numbers, errors), and a small fuzz run in the ASan job.
- [x] **A module that reads the audio in two stages transforms it twice.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:50) `render.c` rd_update, `load_flags` is per stage
    The transforms work in place and the flags start over for each stage, so a second stage with its own `transform` works
    on the first one's result. Reproduced with `wrange` on silence: 0.75 instead of 0.5. No bundled module does this;
    user modules can. Transform once per channel and frame, and warn when two stages ask for different transforms.
- [x] **A comma-decimal locale in the host program breaks every configuration.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:50) strtof and `%f` in `glsl_ext.c`, `render.c`
    The CLI never calls setlocale, but Qt programs such as OBS do. Reproduced by preloading `setlocale(LC_ALL, "")` with
    de_DE: "request 'setautogainattack' expects a number, got '0.1'". Not tried inside OBS. Fix: `uselocale` with a C
    `LC_NUMERIC` on GLava's threads.
- [x] **Say when a module setting gets an unknown word.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 13:31) `-D COLOR_MODE=RAINBOW`, `CENTER=orb`, `CHANNEL=MONO`
    They pass `--check --strict` and act as the value 0, since GLSL reads an undefined name in `#if` as 0. The settings
    files' comments already list the words.
- [x] **Smaller configuration gaps.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 14:07)
    - `-m "my mod"` looks for "my": the request it builds is not quoted (`-s` quotes its own).
    - `-r 'setsmoothfactor inf'` and `setbgf nan ...` are accepted; the pipe refuses them.
    - The default binding (`--pipe`, `--stdin`) refuses a trailing space: `#ff0000 ` and `5 ` (`name = value` trims it).
    - `@file` and `:file` includes do not work in rc.glsl; the docs speak of modules only.
    - "No module was selected" and "No backend available" give no `--status-fd` error event.
    - Shader files are mapped `MAP_SHARED`: one truncated by an editor during a reload could be a SIGBUS (read only).
- [x] **Reload when a configuration file changes.** (p3) [feature] (added 2026-12-31) (done 2026-12-31 15:33) upstream #156
    An opt-in switch: inotify on the directories of the files loaded (editors replace files), debounced, then the same
    soft reload as `#reload`.
- [x] **More requests applied live from the pipe.** (p3) [feature] (added 2026-12-31) (done 2026-12-31 15:19) `render.c` live_requests
    `setgravitystep`, `setfftscale`, `setfftcutoff`, `timecycle` and `settitle` are read each frame or
    are one X call, yet wait for a reload.
- [x] **`-e` with a path.** (p3) [feature] (added 2026-12-31) (done 2026-12-31 15:19) upstream #224: an existing entry file given by its full path is not found
- [x] **A soft reload fires a false beat and stops gravity for a second.** (p2) [bug] (added 2027-01-01) (done 2027-01-01 09:28) `render.c` rd_new, rd_save_pipe
    The next renderer starts with `ur` 1 (gravity's step is 4.2 an update instead of about 0.05) and empty bands, whose
    first sound is always an onset: BEAT_FLASH, BEAT_RING and halo's swell fire on each of backdrop's reloads.
- [x] **A reload that fails on rc.glsl or an env preset leaks a file descriptor.** (p3) [bug] (added 2027-01-01) (done 2027-01-01 11:37) `render.c` the entry file's `open`
    The `recover` jump frees the text but not the descriptor; the `-r` loop's buffer leaks the same way. Close it once read.
- [x] **A stage file added or removed during a load overruns the stages.** (p3) [bug] (added 2027-01-01) (done 2027-01-01 11:37) `render.c` the second scan of the module
    The array is sized by a first scan and filled by a second with no bound. Stop at `count`, calloc it.
- [x] **--watch goes deaf after a watched directory is replaced.** (p3) [bug] (added 2027-01-01) (done 2027-01-01 11:37) `watch.c` note(), watch_poll()
    A path already listed is never watched again and IN_IGNORED is passed over (reproduced).

## Shader modules

- [x] **`SAMPLE_RANGE 1.0` hangs glava until SIGKILL.** (p1) [bug] (added 2026-12-31) (done 2026-12-31 10:54) `util/smooth.glsl` scale_audio; upstream #166 ("it freezes my computer")
    `-log(0)` is infinite and the sampling loops never end; `smooth_parameters.glsl` itself names 1.0 as a value.
    Reproduced on llvmpipe: no frame, SIGTERM ignored; a GPU may hang or reset. Clamp the log's argument and
    smin/smax to the texture, and test at 1.0.
- [x] **The averaging window favours older frames.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 12:24) `util/common.glsl` window macros
    `cos(TWOPI * t / sz)` without parentheses: `window(I, _AVG_FRAMES - 1)` becomes `I / 5 - 1`. The weights are .29 .09
    .51 .97 .83, newest first, instead of .08 .54 1 .54 .08: lag, not smoothing. The pass also divides by the frame count
    rather than the weights, so `setavgframes` and `setavgwindow` change the height (150 px at 1 or 2 frames, 81 at 3, 5
    or 16), the CPU path uses a third shape and `WIN_FUNC` is dead. Fix all together, keeping today's default height.
- [x] **radial: colors and thin lines.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 12:24) `radial/1.frag`, each reproduced
    - Bars over SMOKE or PARTICLES get wrong colors (255,0,0 for #cc3333): `ALIAS_FACTOR` is not clamped, so alpha passes 1.
    - A translucent OUTLINE (a piped `bg` too) has its alpha applied twice: the `APPLY_FRAG` at :128.
    - `BAR_WIDTH=1` and `C_LINE=1` draw nothing: integer division; wrap them in float() as the other modules do.
- [x] **halo: CENTER_OFFSET_X/Y shrink the ring to a speck.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 12:24) `halo/1.frag:51`
    With `FIT 1` (the default) the larger offset is taken off the smaller side: at 900x300 with `CENTER_OFFSET_X=250` the
    ring falls to the 5% floor. Use `min(w/2 - |ox|, h/2 - |oy|)`, and decide what a center past the edge does.
- [x] **radial: bars split or go missing unless NBARS and ROTATE line up.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 13:53) `radial/1.frag:76-83`
    Bars are cut by the screen angle but valued by the rotated one: `ROTATE=1.0 NBARS=40` draws bars of two heights,
    `NBARS=41` loses one, and a piped `rotate` meets it all the time. Take both from ring_index(theta, ROTATE).
- [x] **bars: gaps vanish with setreference, and a window with room for few bars is blank.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 13:53) `bars/1.frag:54-109`
    The half-widths are rounded, the section is not: at 402x200 `setreference 400` loses every gap. 201 px wide with
    `BAR_WIDTH=100` draws nothing (0 bars). Round bar and gap to whole pixels first, and draw at least one bar.
- [x] **circle: C_SMOOTH's soft edge is too dark.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 13:53) `circle/2.frag:27`: straight colors averaged with transparent black
    Edge pixels of a white ring are 36/255 instead of 96. Average premultiplied, then divide by the alpha.
- [x] **graph: JOIN_CHANNELS with DIRECTION -1 dips in the middle.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 13:53) an index of 1.0 reads past the texture
    `util/smooth.glsl` smooth_audio fetches texel `tex_sz`; clamp to `tex_sz - 1`. The earlier JOIN_CHANNELS fix missed it.
- [x] **vu: NEEDLE dials slide out of tall or narrow windows.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 13:53) `vu/1.frag:56`
    The pivot follows the height, the radius the width: at 120x400 with setmirror only the arc's top is left.
- [x] **A small setsmoothfactor blanks the lows.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 10:54) `util/smooth.glsl`: 0/0 with one texel in range
    `setsmoothfactor 0.001` removes the middle bars. Take the nearest texel when the weights are 0, and check the range.
- [x] **Smaller module bugs.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 13:53)
    - `CENTER MINIBARS` ignores INVERT, and its sides are the reverse of halo's ring (`util/ringfx.glsl:318`).
    - radial: `PARTICLE_LIFT 1` leaves the particles inside the bars with BASS_SWELL.
    - wave adds 0.02 a pixel from the middle, so 50 px out everything is white, whatever the palette; make it a setting.
    - `CENTER_OFFSET_X/Y` are not `PX()`, so setreference scales the ring and not its place.
    - `PALETTE_PERIOD 0` with CYCLE draws black; halo's line falls below 1 px in small windows.
- [x] **Gallery and demo presets for the recent features.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 18:57) asked for by the user: go through the
    settings added since the last presets (waterfall, Hz limits, CHANNELS, cursor and others) and every setting no preset shows.
- [x] **A last-frame uniform, and a waterfall module.** (p3) [feature] (added 2026-12-31) (done 2026-12-31 18:50) upstream #233; Neo-vortex/GlavaSharp has a `history` uniform
    `prev` is the previous pass, never the previous frame. A pair of framebuffers for stages that ask gives trails and a
    spectrogram. Written from scratch, nothing borrowed from GlavaSharp.
- [x] **An odd setbufsize writes past the audio buffer.** (p1) [bug] (added 2026-12-31) (done 2026-12-31 17:33) `render.c` transform_fft
    The FFT assumed a power of two: `setbufsize 1000`, 4095 or 6000 wrote past the heap buffer (ASan). It now transforms the
    newest samples that are a power of two and stretches the result.
- [x] **High frequencies also show as low ones.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 17:33) `render.c` transform_fft
    It gives the FFT n real samples as n/2 complex numbers and never separates the result, so a tone at f also stands at
    half the sample rate minus f, and stronger there. Measured: 20 kHz at 44100 Hz fills the bar for 2 kHz; at the default
    22050 Hz, 8 to 11 kHz lands in the bass and middle that are shown. The usual real-FFT step after the transform fixes it,
    but every spectrum then looks different (cymbals no longer move the low bars): decided 2026-12-31, fixed.
- [x] **Frequency limits in Hz.** (p3) [feature] (added 2026-12-31) (done 2026-12-31 16:51) upstream #166, second half
    `SAMPLE_RANGE`, `SAMPLE_SCALE` and `setfftcutoff` have no unit; a lowest and highest frequency through the sample rate.
- [x] **A color for each channel.** (p3) [feature] (added 2026-12-31) (done 2026-12-31 15:33) upstream #195: no COLOR_MODE tells left from right
- [x] **A cursor uniform.** (p3) [feature] (added 2026-12-31) (done 2026-12-31 16:51) upstream #209; polled, since a click-through window gets no motion events

## Command line, status and completions

- [x] **`--copy-config` empties the installed shaders through a symlink.** (p1) [bug] (added 2026-12-31) (done 2026-12-31 10:54) `glava.c:385` opens the source, then truncates the same file
    With `~/.config/glava` (or `--config-dir`) a symlink to a writable install, as `~/.local/etc/xdg` is, every file ends
    at 0 bytes and the exit status is 0 (reproduced). Compare device and inode, and write a temporary file then rename.
- [x] **`--copy-config` overwrites edited files without a word.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 12:24) only the man page says so
    Keep existing files or back them up, with `--force` for today's behavior.
- [x] **Failures that exit 0.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:31) reproduced
    `-C` into an existing unwritable directory prints an error for each file and exits 0. `--completion`, `--list`,
    `--help` and `--version` into a full disk (`/dev/full`) exit 0. `--check -C` copies and never checks.
- [x] **Bash completion runs commands in module names.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:31) `completions/glava.bash`, `compgen -W`
    It expands its word list: a module directory named `$(command)` runs it on `-m <Tab>` (reproduced). Filter the words
    in a loop instead. Also: `--force-mod=halo -D <Tab>` and `~/bin/glava -m <Tab>` offer nothing.
- [x] **The ready event and the window id are lost when an early reload fails.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 11:31) `glava.c:1112`, `reload_kept`
    A reload that fails before the first `ready` counts it as sent, and a caller waits forever (reproduced). Track what
    was really sent.
- [x] **--status-fd: a stalled reader and --print-window.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 13:53) `status.c`, `glava.c:953`, reproduced
    A reader that stops reading freezes rendering, and the first SIGTERM, in write(): poll with a limit and drop events.
    `--status-fd=1 --print-window` sends the events to stderr. A read-only descriptor is accepted.

## OBS plugin

- [x] **The plugin cannot work with OBS 28 or later.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 13:31) `glava-obs/entry.c` reads OBS's GLX context
    OBS dropped its GLX renderer in May 2022 (ca2d02c2c). Its `gl_platform` now has an EGLDisplay where the plugin reads
    a GLXContext, so `create` shares with garbage; the README mentions EGL builds as an exception. Read from OBS's source;
    no OBS here to run. First refuse with a log line. Then pick: copy frames through memory or a dma-buf (no OBS internals,
    works on Wayland), an EGL context in GLava, or drop the plugin. Whichever stays should also draw the texture as
    premultiplied (video_render uses straight alpha blending; setopacity "native" gives premultiplied colors).

## Gallery and example scripts

- [x] **Some gallery presets draw nothing on the GPU, waterfall among them.** (p1) [bug] (added 2026-12-31) (done 2026-12-31 21:27) Seen on the GTX 960 with
    the generated signal too; the tests render in software only.
- [x] **A script that runs every preset and every style and says which do not draw.** (p1) [test] (added 2026-12-31) (done 2026-12-31 21:27) On the real
    display (the GPU) and on Xvfb, with the generated signal: an error, a warning or an empty window fails.
- [x] **Gallery: choose the audio source by itself.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 21:27) The default output when it plays, else the one
    that does (`backdrop_relay` here); ctrl-s steps through automatic, each playing output and the generated signal; silence is said.
- [x] **Gallery: the preset's label on its window, as in demo mode.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 21:27)
- [x] **Benchmark every preset, to compare what they cost.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 22:01) `glava-gallery --test` also measures:
    GPU time a frame, CPU and memory, per preset, as a sorted table and a file to keep.
- [x] **A web interface to explore, tweak and export presets.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 22:01) Short clips of each preset in each
    style, browsed on one page; every setting with a control of its own, the glava window following as it moves; save as a preset of
    one's own, and export to backdrop.
- [x] **The glow costs more than all the rest: draw it at half the resolution.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 22:46) `shaders/glava/util/bloom.frag`
    reads 32 points for each pixel of the window. On a GTX 960 at 800x600 the presets without a glow take 0.84 ms a frame (median
    of 55), those with one 2.65 ms (of 56; `glava-gallery --bench`). Sum it in a smaller stage and scale that up; compare pictures.
- [x] **Gallery: the list in fzx's style.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 21:27) F1 for the keys, ctrl-\ for the actions, its layout and colors,
    or fzx itself.
- [x] **mpd-album-colors.sh gives an artist's albums one color.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 12:39) `examples/mpd-album-colors.sh:29`
    `|` means "or" in an mpc format, so only the album artist is printed (reproduced). Escape it: `#|`. The test's fake mpc
    ignores the format; make it check.
- [x] **Demo mode: one bad preset stops it, a missing one leaves glava running.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 12:39) `examples/gallery_demo.py` tick, go, start
    An exception in the GLib timer removes the timer. `fail()` exits inside a callback, past the cleanup: glava, the
    signal generator and `demo.*` stay (both reproduced). Guard the callbacks, raise instead of exiting, and record child
    pids so closing the gallery ends them, after a SIGKILL too.
- [x] **One unreadable file breaks the whole gallery.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 12:39) `examples/gallery_data.py:82`, `:304`
    A byte that is not UTF-8 or a dangling symlink among the user's presets, or a bad byte in ratings.tsv, is a traceback
    and an empty list. Skip it with a warning; a `check` command could list such files.
- [x] **Saving a preset can seem to do nothing.** (p2) [bug] (added 2026-12-31) (done 2026-12-31 12:39) `examples/gallery_data.py:258-278`, reproduced
    - Saved with a style on: the file is right, but the style stays selected and overrides the edit. Select "own".
    - Over a preset of the other kind (`x/preset` and `x.preset`): the old one still wins, and `gallery.sh` and Python
      disagree on which. Remove the other form, and have gallery.sh ask `gallery_data.py file NAME`.
- [x] **Smaller gallery bugs.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 12:39) reproduced
    - Rating anything deletes the ratings.tsv lines it does not understand, comments included.
    - A style rated 0 cannot be selected again to undo it, even with hidden ones shown.
    - The preview stops halfway without installed shaders (`gallery.sh:150`, set -e).
- [x] **Smaller driver script bugs.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 13:53)
    - pywal-colors.sh and volume-amplify.sh outlive glava until their next write.
    - pywal-colors.sh misses a second change within one second; use `%.Y`.
    - volume-amplify.sh matches pactl's translated text; set `LC_ALL=C` (read only). Its comment on 0 defaults is old.
    - presets.sh with a real `current` directory links inside it and reports success.
- [x] **Install the gallery.** (p2) [feature] (added 2026-12-31) (done 2026-12-31 13:31) meson installs the presets and styles, not the scripts that read them
    Ship it as `glava-gallery`, saying what it needs (fzf 0.40 or later, Python, GTK, rofi).
- [x] **Apply a style in one step.** (p3) [perf] (added 2026-12-31) (done 2026-12-31 15:33) `gallery_editor.py:384` restarts the preview for each of the style's settings
- [x] **The gallery's list looks like fzx's todos, in the user's own fzf colors.** (p2) [feature] (added 2027-01-01) (done 2027-01-01 01:10) `gallery.sh` sets its own `--color`
    over fzfrc's, and its keys take ctrl-s and alt-n from it. Take colors, borders and prompt from the user's fzf
    options; full width with the preview below, columns, a bar of toggles, and the todos module's keys.
- [x] **An index of the clips, for backdrop's menu.** (p3) [feature] (added 2027-01-01) (done 2027-01-01 11:37) Clip files are named by a hash, so nothing else can find a
    preset's. Write `index.json` (preset, style, file) beside them, and the costs `--bench` measured.
- [x] **Try a look on the desktop from the gallery page.** (p3) [feature] (added 2027-01-01) (done 2027-01-01 11:37) A button that has the running backdrop show it live, before
    an export; needs a command of backdrop's that takes a preset file without writing the config.

## Tests, CI and packaging

- [x] **The weekly CI has failed on Arch since 2026-12-21.** (p1) [test] (added 2026-12-31) (done 2026-12-31 10:54) `tests/render.bats:1728`; it blocks the next release's tarball
    Arch's Xvfb 26.1 reports a 1280x1024 monitor on a 320x240 screen (checked with xrandr in a container), so `--monitor
    0` in percent comes out wrong. Give Xvfb `-crtcs 1@320x240` where it has the switch, or clip monitors to the root
    window in xwin_monitors. The `release` job needs every test job.
- [x] **Assertions that cannot fail.** (p2) [test] (added 2026-12-31) (done 2026-12-31 12:39) `[ a ] && [ b ]` and `! cmd` in the middle of a bats test
    `cli.bats:330`, `examples.bats:137, 144, 162, 164, 232, 243, 314`, `gallery.bats:65`, `help.bats:111, 115`. One
    assertion a line and `run !`; run shellcheck on the suites in the lint (SC2314, SC2315).
- [x] **Release builds warn 14 times.** (p3) [chore] (added 2026-12-31) (done 2026-12-31 14:07) `glava/cli_info.c:917`, `:1429`, `:1467`
    GCC's -Wformat-truncation, only with `--buildtype=release` (debug builds, which CI checks, are clean): the help and
    topic code prints module names and summaries into fixed buffers. Build the strings at their size, then have CI's
    install job fail on warnings.
- [x] **CI upkeep.** (p3) [chore] (added 2026-12-31) (done 2026-12-31 15:06) `.github/workflows/ci.yml`, `tools/ci.sh:185`
    checkout and upload-artifact v4 are on the old Node; pin actions to commits (the release job can write). No job has
    `timeout-minutes`. The installed glava is not tested with `help.bats`. No arm64 job, though the PKGBUILD claims aarch64.
- [x] **The Arch package is at 1.27.0.** (p3) [chore] (added 2026-12-31) (done 2026-12-31 19:22) README says it builds the newest release
    `just pkgbuild 1.50.0`, and make it a release step. From 1.53.0 on, add optdepends for glava-gallery (fzf,
    python-gobject, gtk3, rofi).
- [x] **Gallery and shader paths without a test.** (p3) [test] (added 2026-12-31) (done 2026-12-31 15:06)
    `--toggle-demo`, `--refresh`, `--reset`, `gallery.sh --save` and the fzf bindings; pixel tests for whole-number sizes,
    translucent colors, halo's offsets and setreference below 1.
- [x] **bench: compare passes unreliable runs, and a failure loses the rest.** (p3) [bug] (added 2026-12-31) (done 2026-12-31 15:06) `bench/glava_bench.py`
    `compare` ignores skipped frames and `complete: false` (reproduced), and results are written only at the end (read
    only). It needs Python 3.11 (`datetime.UTC`), undocumented.
- [x] **The demo gets stuck when its window is fullscreen.** (p2) [bug] (added 2027-01-01) (done 2027-01-01 13:06) the next preset does not show (reported by the user)
- [x] **A gallery test hung once.** (p3) [test] (added 2027-01-01) (done 2027-01-01 11:37) "a list left open outlives a change of the script" stood for
    eight minutes beside five other suites, then passed 14 of 14, also in the same mix. It has no fake `pactl`, so the list
    asks the real PulseAudio: the first place to look. (It was the fake `fzf`, which read an open stdin for ever.)
- [x] **No benchmark since 1.44.0.** (p3) [perf] (added 2026-12-31) (done 2027-01-01 11:51) five of the seven baselines are from 1.8.0
    Run `just bench` and `just bench-compare`; the ring effects, FLOW, PULSE and wave_l/wave_r came later.
- [ ] **A new benchmark baseline, on a quiet desktop.** (p3) [perf] (added 2027-01-01) the one of 2027-01-01 was too noisy to be one
    backdrop's videos and visualizers shared the GPU: fps spread over 15% in six of eight modules, p95 twice the baseline's, the
    same for 1.62.1. With backdrop stopped, run `just bench-baseline --runs=10`; see then whether halo is slower than in 1.43.

## Docs

- [x] **Docs that contradict the code.** (p3) [docs] (added 2026-12-31) (done 2026-12-31 14:07)
    - README says interpolation is on by default; rc.glsl turns it off. rc.glsl says setaccelfft accelerates the Fourier
      transform; it moves only gravity and averaging to the GPU.
    - `glava help setavgframes` gives 6 as the default; `smooth_parameters.glsl` sets 5.
    - README's test packages lack those `tools/ci.sh deps` has (xdotool, python3-gi, GTK, curl).
    - `--help`'s Environment lacks XDG_CONFIG_DIRS.
- [x] **Document the smoothing settings.** (p3) [docs] (added 2026-12-31) (done 2026-12-31 14:07) SAMPLE_RANGE, SAMPLE_SCALE, SAMPLE_MODE, ROUND_FORMULA
    `glava help SAMPLE_RANGE` has no such topic and `docs/configuration.md` never explains them.

## 5. Other forks (reference)

- Reference only (2026-12-08): GlavaSharp (Neo-vortex, a C#/Rust rewrite, upstream #265); Krzysztofci/bing-glava-suite
  (a Python GUI and multi-instance manager driving GLava, its roadmap asks for a `glava-ctl`, see section 6).
- JACK input (2026-12-31): four forks have tried it, Gravechapa/glava most completely. PipeWire serves most of those
  users, so it is not planned.

## Completed

### 6. Driving GLava from another program (completed 2026-12-10)

What backdrop (github.com/njhoffman/backdrop, `src/visualizer/GlavaVisualizer.js`, `VisualizerManager.js`) works
around today, and what would let it drive GLava as one layer of several (up to four instances per monitor between the
wallpaper and the windows, colors changed live from a menu). Checked against this tree 2026-12-04.

### 7. Gallery: color styles, demo mode, preset editor (completed 2026-12-10)

Asked for 2026-12-10, in three releases. Decided then: the demo's text is a Python/GTK overlay that drives glava; the
user's presets, styles and ratings are in `~/.config/glava/gallery`; styles are shared by every preset.
