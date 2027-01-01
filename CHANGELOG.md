# Changelog

All notable changes to this fork of [jarcode-foss/glava](https://github.com/jarcode-foss/glava) are documented here.
The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).
Upstream releases up to `v1.6.3` (plus 90 later upstream commits, through `6fc0e32`) are not repeated here; see the upstream tags.

## [Unreleased]

## [1.63.1] - 2027-01-01

### Fixed

- The gallery's demo goes on to the next preset when its window is fullscreen, and stays fullscreen on that monitor. Under i3 it got
  stuck: the next window opened hidden below the fullscreen one.

## [1.63.0] - 2027-01-01

### Added

- `glava-gallery web` has Try on the desktop: the preset, as changed on the page, where backdrop draws its visualizers, without saving
  it (needs backdrop's `visualizer try`).
- `~/.cache/glava/gallery/index.json` names each preset's clip in each style, and what `glava-gallery --bench` measured of it, for
  other programs.

### Changed

- Less work in silence and between audio updates: an idle glava pushes no silence while there is no source, and its audio
  thread wakes 11 times a second with a FIFO and 21 with PulseAudio (before: over 90). The audio textures are uploaded and smoothed again only for new sound.
- The renderer changed, so `glava-gallery web` records its clips once more.

### Fixed

- `--watch` goes on after the directory of a loaded file is replaced (a dotfiles manager, a link led elsewhere), and reloads then.
- With `setopacity "xroot"` and `setidlehide`, a wallpaper changed in silence is the one shown when sound returns.
- A reload that fails in `rc.glsl` no longer leaves the file open, and one with a wrong `-r` no longer leaks.
- A stage file added to or deleted from a module while it loads no longer writes past the stages or crashes.

## [1.62.1] - 2027-01-01

### Fixed

- A reload that keeps the window and the audio (`#reload`, `SIGUSR1`, `--watch`) no longer sets off a beat (`BEAT_FLASH`, `BEAT_RING`, halo's
  swell), starts the bass, mid and high levels from nothing, or lets bars drop without `setgravitystep` for a second.
- A reload while the monitor `setmonitor` names is unplugged leaves the window where it is, as the manual says, rather than over the
  whole screen, and does not say again that the monitor is missing.

## [1.62.0] - 2027-01-01

### Added

- `just gallery-clips` records every clip that `glava-gallery web` shows, each preset in every style.

### Changed

- `glava-gallery web` keeps its clips over an update of glava: one is recorded anew only when its preset, style, module's
  shaders or glava's renderer changed. A release and a development build share them, and a clip that no gallery has used
  for a week is deleted. The clips made so far are recorded once more.

## [1.61.0] - 2027-01-01

### Added

- `glava-gallery`'s list: ctrl-y copies the preset's name, alt-y the glava command it stands for; ctrl-r reads the presets
  again.

### Changed

- `glava-gallery`'s list takes its colors, borders and prompt from your own fzf options (`FZF_DEFAULT_OPTS_FILE`,
  `FZF_DEFAULT_OPTS`), and has a plain look without any. It is full width with the preview below; names have their
  module's color, and the bar under it shows which switches are on.
- Its keys: ctrl-e edits a preset (was alt-e), alt-N makes a new one (was alt-n), alt-a steps through the audio sources (was
  ctrl-s), so ctrl-s and alt-n do what your fzf options say.

## [1.60.2] - 2027-01-01

### Fixed

- The tests pass where there is no D-Bus session and on slow machines, so this release carries its source tarball and
  `PKGBUILD`, which 1.59.0 to 1.60.1 lack. glava itself is as in 1.60.1.

## [1.60.1] - 2026-12-31

### Fixed

- `glava-gallery`'s list opens with fzf 0.40 to 0.51 again (Ubuntu 24.04 has 0.44): since 1.59.0 it passed options only a
  newer fzf knows, and fzf refused to start.

## [1.60.0] - 2026-12-31

### Added

- Shaders: `#request uniform "half" NAME`. The stage is drawn at half the window's width and height first, with its
  `uniform bool _HALF_PASS` true, and then at full size, reading that picture as NAME: for soft, costly things.

### Changed

- The glow (`BLOOM`) costs about half of what it did, less than a third where it is wide, and looks the same: it is summed
  at half the window's size. On a GTX 960 `bars-aurora` takes 1.8 ms a frame instead of 3.6.

## [1.59.0] - 2026-12-31

### Added

- Gallery: it finds the sound by itself. Its windows and demo mode listen to the default output while that plays, else to an
  output that does (music sent elsewhere, or relayed from another machine), and follow when it changes. ctrl-s (`a` in
  the demo) steps through automatic, each output that plays and the generated signal; the line under the list says which,
  and when it is silent.
- Gallery: each preset's name over its window, as in demo mode (alt-l hides them).
- `glava-gallery --test`: runs every preset, and every style with each module (`--all`: every pair), and names those that
  fail, warn, draw nothing or do not move.
- `glava-gallery web`: the gallery in the browser. A short clip of each preset in every style, and a control for each setting,
  which a glava window follows as it moves. What you make is saved as a preset of your own or exported to backdrop (3.131 or later).
- `glava-gallery --bench`: what each preset costs (time a frame, CPU, memory), as a table, in the preview and on the web page.
- Gallery: f1 lists the keys in the preview, ctrl-\ opens a menu of what can be done with the preset, presets that run are
  marked, and the list has colors.

### Changed

- Gallery: the generated signal swells and fades. Its steady level pinned the VU meters, which looked stuck.

### Fixed

- Gallery: switching the audio reaches the windows that are open. One opened on a silent output stayed empty (the waterfall,
  bars, graph and wave draw nothing in silence).
- Gallery: demo mode no longer prints GTK's warnings about the desktop's theme and the accessibility bus.

## [1.58.1] - 2026-12-31

### Fixed

- Gallery: leaving demo mode waits until the demo has ended, and ends one that hangs on its way out. It took a demo that
  had only begun to exit for gone.
- Gallery: a list left open while glava is updated no longer ends in a syntax error.
- The test that `volume-amplify.sh` leaves no `pactl` behind failed in containers whose first process collects no ended ones.
- CI's lint with shellcheck 0.12, which Arch now has: it refused `-s bats`, so 1.58.0's release got no tarball.

## [1.58.0] - 2026-12-31

### Added

- The `waterfall` module: the spectrum's history scrolling away, falling, rising or sideways as a spectrogram, with three
  gallery presets (upstream #233).
- A `last` uniform for modules: what the same pass drew in the frame before, for trails and histories.
- 31 gallery presets, for the settings none showed: a color for each channel (`bars-channels`, `halo-channels` and more),
  frequency limits (`bars-bassline`, `graph-voice`, `waterfall-bass`), the flowing and bass-driven color modes, `circle`'s
  other centers, `halo-comets`, `halo-corner`, `radial-sun`, `vu-studio`, and two modules to start your own from: `trails`
  (`last`) and `cursor-light` (`cursor`).

- Each release has an Arch `PKGBUILD` attached, and the package names what `glava-gallery` needs as optional
  dependencies. The copy in the repository is at 1.51.1 (it was at 1.27.0).

### Fixed

- Rating a preset in the gallery's demo mode updates the list again, and rating it 0 goes on to the next one.

## [1.57.1] - 2026-12-31

### Fixed

- The spectrum no longer shows every frequency twice: a tone also stood at half the sample rate less its own frequency,
  and stronger there, so at the default 22050 Hz sound from 8 to 11 kHz moved the low and middle bars. The lows keep their
  height; bars in between stand a little higher than before, and high sounds no longer move the low ones.
- A `setbufsize` that is not a power of two (or one `setbufscale` makes so) no longer writes past the audio buffer.

## [1.57.0] - 2026-12-31

### Added

- `SAMPLE_LOW_HZ` and `SAMPLE_HIGH_HZ` in `smooth_parameters.glsl`: the lowest and highest frequency the spectrum shows, in
  Hz (upstream #166).
- `setfifoformat` (s16, s24, s24_32, s32, float) and `setfifochannels` (1 to 8), for FIFO writers that do not send 16-bit
  stereo.
- A `cursor` uniform for modules: where the pointer is in the window (upstream #209).

## [1.56.0] - 2026-12-31

### Added

- `--watch`: reload when a configuration or shader file glava loaded changes (upstream #156). A file saved with an error
  leaves the running shaders.
- `COLOR_MODE CHANNELS`: the left channel takes the first half of `PALETTE`, the right the second (upstream #195).
- `setfullscreencheck covered`: pause only while the focused fullscreen window covers all of GLava's window, so one on
  another monitor keeps moving. `true` still pauses for a fullscreen window anywhere.

### Changed

- Gallery: choosing a style in the editor starts the preview again once, not once for each of its settings.

## [1.55.0] - 2026-12-31

### Added

- `settitle`, `setgravitystep`, `setfftscale`, `setfftcutoff` and `timecycle` sent with `--pipe` (`#request ...`) apply at
  once; they waited for a reload.
- `-e` takes a full path (upstream #224). Plain includes in that file are looked up beside it.

### Changed

- A reload with another `settitle` renames the window instead of making a new one.

### Fixed

- PulseAudio: a suspended sink froze the picture where it was. It now counts as silence, and the audio comes back with it.
- Window titles with characters outside ASCII are set as UTF-8 (`_NET_WM_NAME`).

## [1.54.1] - 2026-12-31

### Changed

- `just bench` goes on past a module that fails and records the others (exit status 1), Ctrl-C keeps the modules measured
  so far, and a baseline is only written from a run that measured every module reliably. The script now runs on
  Python 3.8 instead of 3.11.
- CI: actions are pinned to commits and moved off the old Node, every job has a time limit, the installed glava is tested
  with the help tests too, and an arm64 job runs the suite.

### Fixed

- circle and radial: with `setreference` in a small window, a ring (or radial's bars) thinner than a pixel broke up into
  dots. It keeps a width that shows; 0 still turns it off.
- `just bench-compare` passed runs with skipped frames, runs cut short and runs with failed modules; it now names them and
  exits 1.

## [1.54.0] - 2026-12-31

### Added
- wave: `BRIGHTEN` (`--pipe=brighten`), how much each pixel from the center line brightens the color. It was fixed at
  0.02, which turns everything 50 pixels out white; 0 keeps the palette's color.
- `rc.glsl` can `#include` files as `@file` and `:file`, as modules do.
- `glava help SAMPLE_RANGE` and the other smoothing settings, explained in `docs/configuration.md` too.

### Changed
- `CENTER_OFFSET_X` and `CENTER_OFFSET_Y` (radial, circle, halo) scale with `setreference`, as the ring they move does.
- `CENTER MINIBARS` has each channel on the side the ring around it has it (in halo and circle they were swapped), and
  follows `INVERT`.

### Fixed
- radial: bars were cut in two, or one went missing, unless `ROTATE` and `NBARS` lined up. An odd `NBARS` draws one less.
- bars: `setreference` could lose every gap; bars and gaps are now whole pixels. A window too narrow for two bars was blank.
- circle: `C_SMOOTH`'s soft edge was far darker than its coverage.
- graph: `JOIN_CHANNELS` with `DIRECTION -1` dipped in the middle.
- vu: a `NEEDLE` dial too narrow for its height slid out at the bottom; it now sits in the middle.
- radial: with `BASS_SWELL`, `PARTICLE_LIFT 1` left the particles inside the bars.
- `PALETTE_PERIOD 0` drew black; the colors now stand still. halo's line faded out when `FIT` shrank it in a small window.
- `--status-fd`: a reader that stopped reading froze the picture and the exit. It now loses whole events, and a `dropped`
  event says how many once it reads again. `--status-fd=1 --print-window` sent the events to stderr, and a descriptor
  open only for reading was accepted.
- The first frames could draw leftover memory as sound.
- Example scripts: pywal-colors.sh and volume-amplify.sh end when glava does, not at their next change; pywal-colors.sh
  sees two changes within a second; volume-amplify.sh works in every language; presets.sh refuses a real `current` directory.
- `-m` takes a module name with a space; `-r 'setsmoothfactor inf'` and the like are refused; a `--pipe` value for the
  default binding may end in spaces; a missing module, window backend or audio backend is a `--status-fd` error event.
- A configuration file cut short by an editor while a reload reads it cannot end glava.

## [1.53.0] - 2026-12-31

### Added
- `glava-gallery`: the gallery of example presets is installed as a command, with a man page and zsh and bash
  completions. `glava-gallery --help` says what it needs. It refuses an fzf older than 0.40 instead of failing in it.
- A module setting with a word its module does not know (`COLOR_MODE=RAINBOW`, `CENTER=orb`) is warned about, with the
  right spelling when only the case is wrong; with `--check --strict` it is an error. It acted as the first value, silently.

### Removed
- The OBS Studio plugin. It read the GLX context of OBS's renderer, which OBS 28 (2022) replaced, so it could not work with
  any current OBS: capture the GLava window instead. Builds that pass `-Dobs=disabled` still configure; `-Dobs=enabled` is
  an error, and `obs_plugin_install_dir` is gone.

## [1.52.1] - 2026-12-31

### Added
- `gallery_data.py check` names the preset and style files that cannot be read.

### Fixed
- `mpd-album-colors.sh` gave all albums of an artist the same color.
- Gallery: one unreadable file (a dangling link, not UTF-8) among your presets, styles or ratings left the list empty. It
  is skipped with a warning.
- Gallery: colors saved while a style was selected stayed hidden behind the style, and a preset saved over one of the
  other kind (`NAME.preset`, `NAME/preset`) could keep showing the old one, which is now kept as `.bak`.
- Gallery: rating a preset deleted the comments in `ratings.tsv`; a style rated 0 can be chosen again to undo it while the
  hidden ones are shown; the preview was cut short without installed shaders.
- Demo mode goes on past a preset that cannot be started or was deleted, and leaves no glava running when it is killed.

## [1.52.0] - 2026-12-31

### Added
- Started before the compositor (from a session's autostart), GLava copies the wallpaper as before, and now reloads for
  `setopacity "native"` once a compositor runs.

### Changed
- `--copy-config` keeps a file you changed as `FILE.bak` (`.bak.1`, ...) before it writes the new default, and leaves
  files that are the same alone.
- The number of averaged frames and the window no longer change the height of the visuals. The default looks as tall as
  before; with `setavgframes` 1 or 2, or `setavgwindow false`, it was almost twice as tall: raise `AMPLIFY` to get it back.

### Fixed
- The averaging window weighed older frames more than new ones, which made the visuals lag.
- radial: bars over particles or smoke had wrong colors, a translucent `OUTLINE` was too dark, and `BAR_WIDTH=1` and
  `C_LINE=1` drew nothing.
- halo: `CENTER_OFFSET_X` and `CENTER_OFFSET_Y` shrank the ring to a speck in windows with room for it.

## [1.51.1] - 2026-12-31

### Fixed
- A quote in the comment after a `#request` hid the requests below it. Comments after a request are now read as
  comments, and an argument whose closing quote is missing is an error that names its line.
- Shader and settings files GLava refused: more than one blank after `#define`, Windows line endings, a byte order mark,
  `#if(1)` and `#endif//comment`, a color at the start of a line, and a `#` in a comment that touches a color.
- `#request settitle ""` and other empty quoted arguments; a bare `#request` took the next line as its arguments.
- `--define` over a setting whose comment goes on over several lines left the end of the comment behind.
- Line numbers in shader errors: each `#request` above lowered them by one, each `#define` without a value raised them.
- A module that binds the same audio channel in two stages got its transforms applied twice. They run once a frame, and
  GLava warns when the stages ask for different ones.
- Built with clang, GLava ignored the window states of the `--desktop` presets (`below`, `pinned`, ...).
- Numbers in the configuration were refused inside a program with a decimal-comma locale (OBS, Qt).

## [1.51.0] - 2026-12-31

### Added
- `--check` refuses a `setxwintype` or `addxwinstate` value that window managers do not know; a normal run warns.

### Changed
- GLava asks the window manager to keep the position given with `setgeometry` or `setmonitor`, which xfwm4 and KWin
  ignored before (upstream #221). The geometry `rc.glsl` ships still leaves the place to the window manager.
- A desktop window, one kept `below` or one that clicks pass through never takes the keyboard: closing the last other
  window focused GLava, and Alt+F4 then closed it (upstream #225, #236).
- The GLX window no longer asks for multisampling, which nothing used: less video memory at large sizes.
- `--copy-config` together with `--check` is an error; it used to copy and skip the check.

### Fixed
- `--copy-config` exits 1 when a file could not be copied, and `--help`, `--list`, `--version` and `--completion` when
  their output could not be written.
- A `#line` with an unknown source number in a shader that does not compile crashed GLava.
- `--status-fd` and `--print-window` reported no window when a reload failed before the window was up.
- bash completion ran a command in the name of a module (`$(...)`). It also completes after `--force-mod=NAME` and
  `--color=`, and for a glava typed as `~/PATH`.

## [1.50.1] - 2026-12-31

### Fixed
- On a PulseAudio server (not PipeWire) audio arrived about once a second, in blocks of up to 2 s, since 1.16.5: the
  capture asks the server for a low latency again.
- `--copy-config` emptied the installed shaders when the user's configuration directory, or a file in it, was a link to
  them. A linked directory is now an error, and a linked file stays a link.
- `SAMPLE_RANGE 1.0`, the whole FFT output, hung glava until it was killed (upstream #166).
- A smoothing range of about one FFT texel (a very small `setsmoothfactor`) takes that texel's value instead of 0/0.
- The tests on Arch's Xvfb 26.1, which reports a 1280x1024 monitor whatever the screen's size.

## [1.50.0] - 2026-12-12

### Added
- `glava help [TOPIC]`: a page for each command, module (`glava help bars`), request (`setopacity`), value a switch or
  a request takes (`native`, `pulseaudio`, a `--list` kind), module setting (`BLOOM`, in every module that has it) and
  entry file. An unknown topic is an error (exit 2).
- `glava --list=topics` lists the topics and `glava --list=values` the values of every switch and request, each with a
  one-line summary.
- `glava completion zsh|bash|fish`, the same as `--completion=SHELL`. `glava COMMAND --help`, `-h` and
  `glava help COMMAND` print the same page.
- The zsh completion shows a summary for every value it offers (modules, backends, `--list` kinds, request values,
  GLSL types, shells, `--color` values, PulseAudio sources) and offers the commands and the switches in groups of
  their own; bash and fish complete the commands, help's topics and completion's shells.

### Changed
- `--help` follows one layout, shared by every help page: a summary line, then Usage, Description, Commands,
  Switches, Environment, Files, Examples and See also. Descriptions wrap in one column to `FZF_PREVIEW_COLUMNS`,
  `COLUMNS` or the terminal's width (at most 100, 80 when none is known), with allowed values and defaults in
  parentheses; headings are bold, commands and switches in one accent color, placeholders dim.
- `CLICOLOR_FORCE` colors the help as `FORCE_COLOR` does, and `NO_COLOR` now wins over both; a value of `0` no longer
  forces color.
- The switch descriptions in `--list=options` and in the zsh and fish completion are the help's.

## [1.49.1] - 2026-12-10

### Fixed
- Tests that failed CI now and then: zsh completion on a slow machine, and a wait for the X server without a limit. A
  render test that runs out of time now shows what was stuck.
- The palette's reload test took two minutes with uutils' `timeout`, and reloaded nothing with GNU's.

## [1.49.0] - 2026-12-10

### Added
- `--pipe`: `#reload ID` gives its ID back in the `reload` or `reload_failed` event (`"id"`), so a program that asks for
  several knows which one it is told about.
- `--pipe`: `#undef NAME` drops a `#define`: the next reload goes back to the `-D` value, or the module's own.
- `--pipe`: lines can be 4095 characters long (127 before), and so can the default of a binding (`@fg:(...)`, 255 before).

### Changed
- A reload keeps the idle state and how long it had been silent, instead of starting `setidle`'s wait again.
- `--pipe` without a name no longer warns that no shader reads it: it may be there for the commands.
- `--pipe` refuses `nan` and `inf`, which stayed over reloads.

### Fixed
- `--status-fd`: after a reload while idle, the `idle` event for `off` could go missing when sound came back, or a second
  `on` come.
- `#request NAME TRUE` (or `True`, `FALSE`, `False`) on the pipe made every later reload fail; `rc.glsl` and `-r` take them too now.
- A module that binds `audio_r` before `audio_l` no longer shows the left channel on the right.
- Error line numbers after a binding with a default at the end of its line, when nothing is piped to it.

## [1.48.0] - 2026-12-10

### Added
- Gallery: demo mode (ctrl-d in the list, or `just demo`). The presets one after another, 20 seconds each, with the
  preset's name and rating over the window and keys in it: the next preset or style, ratings, the settings, frame rate
  and resource use, sample or live audio, pause. The list's cursor follows.
- `--status-fd`: `key` events, for the keys pressed in the window.
- Gallery: a preset editor in rofi menus (alt-e, or e in demo mode; alt-n a new preset). Every setting of the module,
  with what it does and takes beside the list, the palette color by color, and the window and audio settings. Changes
  show at once, and are saved over the preset or under a new name in `~/.config/glava/gallery`; colors can be saved as a
  style.

## [1.47.0] - 2026-12-10

### Added
- Gallery: 25 color styles for every preset (`styles/*.style`), from fire and ice to flowing and bass-driven ones. The
  list shows how many each preset takes; shift-left and shift-right step through them.
- Gallery: ratings of a preset in a color style. alt-1 to alt-3 rate it, alt-0 hides it, alt-r reports which modules,
  styles and settings are liked best and what to try next. Ratings, and presets and styles of your own, are in
  `~/.config/glava/gallery`.
- `COLOR_MODE FLOW`, the palette moving along the spectrum, and `PULSE`, the palette followed by the bass, in every
  module.

### Changed
- The gallery now needs python3.

## [1.46.0] - 2026-12-10

### Added
- halo, radial and circle: `CENTER` fills the inside of the ring with a glowing `ORB`, `RIPPLES`, the `WAVE`form, a round
  `SCOPE`, turning `MIST`, falling `SPARKS` or `MINIBARS`; `BEAT_RING` throws a ring off on each beat.
- radial: halo's particles (`PARTICLES`, from the bars' tips with `PARTICLE_LIFT`) and smoke (`SMOKE`).
- halo: `RING_AMPLIFY` makes its ring the circle module's line, pushed out by the spectrum, with particles rising from it.
- `BASS_SWELL` in bars, graph, wave, radial, circle and halo: they grow with the bass.
- Shaders: the `wave_l` and `wave_r` uniforms, a channel's newest samples beside `audio_l`'s spectrum.
- Gallery: 23 presets for these, from `halo-circle` to `radial-inferno`. Everything is off by default: nothing that was
  set up before changes.

## [1.45.0] - 2026-12-10

### Added
- Gallery: 26 more presets, so every module's main settings have one: each module as installed (`circle`, `graph`,
  `radial` and `wave` now too), bars that flash, hang or cross the window, filled and pulsing circles, a joined graph, a
  radial rising from the edge, a neon wave, halo's sparks and smoke, cream VU dials and more. The colorful `circle`,
  `graph` and `wave` presets are `circle-hue`, `graph-gradient` and `wave-cycle` now.

### Changed
- Gallery: Enter on a preset that is running turns it off; the preview says when one is running.
- `setfocused false`, the default, now does what it says: GLava's window opens without taking the keyboard focus, where
  the window manager honors `_NET_WM_USER_TIME` (i3 does). It had no effect before. `setfocused true` for the old way.
- Gallery: the windows leave the focus with the list.

### Fixed
- The documentation and the `bars-outward` preset had `bars`' `DIRECTION` backwards: 0, the default, has the low
  frequencies in the middle, 1 at the edges.

## [1.44.1] - 2026-12-09

### Fixed
- Benchmarks: `compare` judges CPU time per frame (`cpu_ms`) instead of per second of wall time, which rises with the
  frame rate and so flagged a module that only drew more frames. `history --metric cpu_ms` shows it over time.

## [1.44.0] - 2026-12-09

### Added
- halo: `FIT` (on by default) draws the ring and the particles' rise smaller, all by one factor, in a window too
  small for them (under about 630 px with the defaults), instead of letting them run off its edges. Windows that
  hold them draw as before; `FIT 0` keeps the sizes as set.
- Benchmarks: `--baseline-add` adds the modules a baseline lacks (a new module) without re-measuring the others.
  halo and vu are in the GTX 960 baseline now.

## [1.43.0] - 2026-12-09

### Added
- halo: `RISE INWARD` sends the particles toward the center instead of away; `PARTICLE_SHAPE STREAK` draws them
  three times as long along the way they go; `SMOKE_SPEED` and `SMOKE_SCALE` set how fast the smoke drifts and the
  size of its puffs (both `--pipe` bindings). Gallery presets `halo-spectrum` (spectrum colors, streaks) and
  `halo-drift` (drifting colors, inward).

## [1.42.1] - 2026-12-09

### Fixed
- PulseAudio with no `setsource` (or `auto`): glava started before the sound server (a session autostart ahead of
  pipewire-pulse) exited with "Could not open pulseaudio mainloop"; it waits for the server now, as a named source
  always did. The default sink's monitor is looked up once the server is there, and when the default sink changes
  the stream follows it on any server (PulseAudio moved it itself; one that does not now gets it moved).
- OBS plugin: a second GLava source took over the first one's state (an error in either could close OBS, and
  removing one stopped the other); it is refused now, with a message in OBS's log, until the first is removed.
  A new source starts at 512x256 rather than 0x0 (which never showed), and the source no longer draws a texture
  being freed while its options change.
- `setbufscale` above 1 with `setaccelfft false`: frames between audio updates drew the raw wave instead of the
  spectrum, so the visualizer flickered between the two whenever the frame rate outran the audio. An upstream bug.
- `setopacity xroot` ended glava with "BadAccess" where the X server has MIT-SHM but cannot attach glava's shared
  memory (a display forwarded over SSH, Xvfb in a container): it copies the root without shared memory then.
- Completions: bash and fish offered `--stdin`'s type as the next word, which glava does not take (only
  `--stdin=TYPE`); zsh offered no other option after `-C`, `--list` or `--help`, though they read `--config-dir`,
  `-m`, `-v` and `--color`.
- `setframerate` below 0 and `setidle` below 0, infinite or NaN are configuration errors (and refused through
  `--pipe`), as the other numeric requests are, instead of being taken as they came.
- `--status-fd`: a value cut at the line's limit could end in the middle of a UTF-8 character, which strict JSON
  readers refuse; it ends on a whole one now.

## [1.42.0] - 2026-12-09

### Added
- The `halo` module (upstream #58): a ring with particles rising off it, each as bright as the spectrum at its angle
  and swelling on the beat, over smoke drifting outward (`SMOKE`) with a glow. It keeps no state between frames, so
  it runs wherever the other modules do. A gallery preset, `halo`.

### Fixed
- `BLOOM` with `setopacity none` or `xroot`: translucent pixels (anti-aliased edges, translucent colors) came out
  far darker, a 25% opaque color at about 1/16 of its brightness, since blending was on while the stages drew into
  their textures. The stages store what they draw now; circle's second pass gets the same fix.
- `setsmoothpass false` (with `setaccelfft true`, the default) drew nothing: the stage drew with the GPU FFT's
  averaging program into its one-row texture. An upstream bug.
- An `#include` cycle (a file including itself, directly or through another) crashed with a stack overflow; it is a
  configuration error now, naming the include, once nested 32 deep.
- A failed framebuffer or shader program, and a failed start of the audio thread, end through glava's own error
  path, so the OBS plugin recovers instead of OBS aborting; and the OBS plugin no longer leaks the audio buffers
  each time a source stops on an error.

## [1.41.0] - 2026-12-09

### Changed
- An audio texture a stage requests but its compiled code does not read (as `wave`'s other channel with `CHANNEL LEFT`
  or `RIGHT`) is no longer transformed and uploaded every frame; `-v` names each one.

## [1.40.0] - 2026-12-09

### Added
- Gallery presets: `bars-bloom-tinted` (`BLOOM_COLOR`), `vu-stacked` (`LAYOUT STACK` with `PEAK_NEEDLE`) and `wave-mix`
  (`CHANNEL MIX`).

### Changed
- `vu`: `LAYOUT AUTO` with `STYLE LEDS` stacks the two ladders in a window wider than tall (and puts them side by side
  in a tall one), so each runs the window's length; it was the dials' layout, which gave two short ladders.
  `LAYOUT SIDE` keeps the old look. `NEEDLE` is unchanged.

## [1.39.0] - 2026-12-09

### Added
- `--pipe`: `#request setframerate` applies at once.
- OBS: the source's "GLava options" property is passed to GLava (it was ignored), quoted as in a shell. Options that
  exit, print or open a window are refused with a log line, and an error in the options or the configuration stops
  the source instead of closing OBS.
- `--status-fd`: an `idle` event (`state` `on` or `off`) when drawing pauses for silent input and when it resumes,
  and a `monitor` event with `state` `present` when the monitor glava follows comes back.
- `circle`: `COLOR_MODE SPECTRUM` colors the line by angle and `LEVEL` by how far it reaches out (they drew the first
  color), and `INNER`, the `--pipe` binding `bg`, fills the inside of the ring (transparent by default).

### Fixed
- Audio input errors (no PulseAudio server, a FIFO source that is not a FIFO, the capture mainloop failing to
  start) end glava through its error path: inside OBS they stop the source rather than OBS, and a source stopped
  this way first ends its audio thread.
- `presets/two-pass-glow` (the user module example): the glow no longer wraps round to the window's far edges, and
  it is summed with premultiplied alpha, so it no longer darkens toward transparent pixels; it is added to the image
  as `BLOOM` does.

## [1.38.0] - 2026-12-09

### Added
- `--pipe`: a binding no shader stage reads warns on standard error and sends a `pipe` status event (`state` `unused`):
  a typo, or a `-D` that replaced the setting holding the binding (`-D PALETTE=...` drops `@fg`).
- `--pipe #request setversion` and `setshaderversion` are checked when they arrive (OpenGL 3.3 or 4.0-4.6; GLSL 330
  or 400-460), as the other kept requests are, instead of failing at the next reload.
- Colors (`#...` in shaders, `setbg`, piped `vec4`) take `#rgb` too.

### Changed
- Request integers are decimal everywhere (`010` is 10, as the pipe read it; `0x` for hex): `rc.glsl` read them in
  base 0.
- Tests: each xvfb-run waits for its X server to exit; in CI (`GLAVA_TEST_TOOLS_REQUIRED=1`) a test that would skip for
  a missing tool fails, and the log lists the skipped subtests. No fixed waits for windows and zsh completion;
  screenshot tests skip properly when their tools are missing.
- CI: a push to master no longer cancels the run in progress (each release commit gets a full run before its tag);
  the weekly run no longer cancels or is cancelled by a push; the tarball job installs only its own dependencies.
- Completions: bash completes `--define=` and `--config-dir=`; bash and fish offer `--monitor none`.
- The version from git describes only `v1.2.3` tags.
- `DRIFT_STOPS 1` shuffles its stops two or three times a pixel instead of four (the same sequence).
- `--version` comes from `git describe` at each build, not at configure: a build directory no longer reports the
  commit it was configured at.

### Fixed
- A configuration error in a soft reload no longer ends glava: a `--pipe` `#define` the preprocessor refuses
  (`#define COLOR #zz`, an `@name` with no default), or a request in an edited `rc.glsl` whose handler refuses it.
  The reload is undone, as for a shader that does not compile, with a `reload_failed` event, and frees what it
  allocated.
- A `SIGTERM` (or `SIGUSR1`) during a `--pipe` `#reload` was lost, or written to the renderer being freed: glava kept
  running. A terminate is now always recorded, and wins over a pending reload.
- An idle glava (`setidle`, silent input) or one paused behind a fullscreen window no longer stops following
  monitor changes, forced geometry, `setforceraised` and the desktop-layer raise.
- `graph` premultiplies its alpha for native transparency without `ANTI_ALIAS` too.
- `graph`'s `JOIN_CHANNELS` joins the channels at the bin both show at the center (it took the left channel's highs
  and the right's lows), and costs nothing when off.
- Colors: `#fff` was red, and a lone `#` black. `#fff` now means white; a lone `#` or any length but 3, 6 or 8
  is an error.
- `--status-fd`'s exit event gives the status when the audio input exits (no FIFO, no PulseAudio); a `#` as the
  last byte of a shader file no longer reads past it.
- OBS plugin: its first start ended at once (a terminate sent while nothing ran stayed pending).
- README and the Arch package name libXrandr, which `setmonitor` needs since 1.33.0; README's test packages match CI.
- CI: teardown shows a leftover process's state and wait channel.
- Docs: the `--pipe` binding example shows the palette (`@fg`, `@fg2`); `glava -h`'s `setsamplesize` is bytes of
  16-bit stereo (1024 = 256 frames) for PulseAudio and the FIFO; `nativeonly` skips its shader stage; the man page
  lists `image` among the requests the pipe refuses and says when the `reload` event comes; CONTRIBUTING names
  the checks to run.
- `DRIFT_STOPS 1` with more than 8 PALETTE colors drifts through the first 8 (it indexed past its shuffle, an error
  on some drivers); `graph` no longer initializes a global from a uniform, which GLSL 3.30 forbids.
- `setidle`: the `vu` meters' held peak could stay lit after glava went idle on a fast renderer (no vsync): the
  check that the levels had come to rest measured their move per frame, which at 1500 frames a second is too small
  to see. It is now per second, whatever the frame rate.
- `setopacity "xroot"`: a `_XROOTPMAP_ID` naming a pixmap that is gone (a wallpaper setter that exited) ended glava
  with an X error (BadDrawable); it copies the root window instead. A root whose pixel format OpenGL cannot take
  (8 bits a pixel, 24 packed) aborted glava; it is converted (through the visual's masks or its colormap), and a
  32-bit root is copied rather than left black.
- A `setversion` the driver lacks ended glava with a bare X protocol error (BadMatch); it is a config error naming
  the version (also a `--status-fd` error event), and glava exits with status 2, as for other config errors.
- The FIFO input held one update (`setsamplesize` bytes, up to 4 MiB) on its thread's stack: past the stack's size
  (a thread inside another program, OBS, or a low `ulimit -s`) glava crashed. It is on the heap, and so are
  `setbufscale`'s averaged buffers.
- A `setbufsize` / `setbufscale` wider than the driver's `GL_MAX_TEXTURE_SIZE` ended glava with "Error in frambuffer
  state"; it is a config error naming the limit.

## [1.36.0] - 2026-12-08

### Added
- `vu`: `LAYOUT` (`AUTO`, `SIDE`, `STACK`), `FLIP` for the LED ladders' direction, `PEAK_NEEDLE` (a thin needle at the held peak), and one meter under `setmirror`'s mono (`DISABLE_MONO 1` keeps two).
- `BLOOM_COLOR` tints the glow (`#00ffff`, or `#00ffff80` halfway); the default keeps the colors drawn.
- `graph` draws one spectrum across the window under `setmirror`'s mono, as `bars` does: lows on the left, highs with `DIRECTION -1` (`DISABLE_MONO 1` keeps the two halves).
- `wave`'s `CHANNEL`: `LEFT` (as before), `RIGHT` or `MIX`.
- `circle` takes `radial`'s `CENTER_OFFSET_X`, `CENTER_OFFSET_Y` and `BASS_PULSE`.

### Changed
- Bloom's taps turn by a different angle at each pixel: a large `BLOOM_RADIUS` no longer draws faint copies of a thin line (wave, circle), only a fine grain. One rotation per pixel keeps it as cheap as before.
- `bars` uses the shared `util/orient.glsl` for `MIRROR_YX`, as `graph` and `wave` do.

### Fixed
- Bloom glowed with the opposite edge for a tap landing exactly on the right or top edge.
- Configuration docs: a piped `fg` binds the installed palettes' first color (a `PALETTE` of your own binds nothing unless it writes `@fg:`), and `circle` has `BASS_PULSE`.

## [1.35.0] - 2026-12-08

### Added
- An `fg2` binding: the first two palette colors of `bars`, `graph` and `radial` are `@fg` and `@fg2` (`PALETTE @fg:#3366b2, @fg2:(@fg:#a0a0b2)`), so `--pipe=fg --pipe=fg2` gives a two-color palette in every `COLOR_MODE`, each color keeping its default until its first value. `fg` alone still draws one color: `fg2` follows it until it has a value of its own. `circle`'s and `wave`'s one palette color is `@fg`.

### Changed
- `fg` binds the first palette color, not the whole `COLOR`: a piped `fg` now goes through `COLOR_MODE` (and `BEAT_FLASH`) like the palette's own colors. With `fg` alone the result is the same one color as before. A copied config with its own `COLOR @fg:...` keeps it.
- The `vu_l`, `vu_r`, `peak_l` and `peak_r` uniforms (and the `vu` module) read the level as captured: `setautogain` no longer moves them.

### Fixed
- A `--pipe` binding whose default holds another binding (`@fg2:(@fg:#a0a0b2)`, `@level:(@amp:1.0)`) never bound the outer one: its name was read up to the inner binding's `:`, so values piped to it were ignored.
- The `vu` meters no longer freeze partway down when glava goes idle: it keeps drawing until the levels and the held peak have come to rest.
- `wave` with a translucent color: it had no premultiply stage for native transparency, and its brightening away from the center line raised the color's alpha.

## [1.34.0] - 2026-12-08

### Added
- A `vu` module: two VU meters, the left channel and the right. `STYLE NEEDLE` draws analog dials with a red zone above 0 VU and a peak lamp; `STYLE LEDS` draws segmented ladders colored along `PALETTE` (green to red), with a held peak segment. `VU_REFERENCE` sets the level that reads 0 VU (-18 dBFS by default) (upstream #208).
- Shader uniforms `vu_l`, `vu_r` (each channel's level in dBFS with a VU meter's 300 ms ballistics) and `peak_l`, `peak_r` (its peak, held 1.5 s, then falling 20 dB a second), for modules of your own.
- Bloom in every module: `BLOOM` (percent, 0 is off and skips the stage) adds a glow around what the module draws, reaching `BLOOM_RADIUS` pixels; `BLOOM_REACT` is how much of it follows the music's level; both are `--pipe` bindings (upstream #204).
- `graph` and `wave` take `MIRROR_YX 1`, as `bars` does: they run along the window's height. `graph`'s `INVERT 1` then grows it from the right edge (upstream #217).
- Configuration docs: a "Bloom" section, a "Layouts" section (split, mirrored and vertical layouts, and keeping a vertical module along a monitor's edge) and a "VU meters" section; gallery presets `bars-outward`, `bars-vertical`, `graph-vertical`, `wave-vertical`, `vu` and `vu-leds` (upstream #191, #178).

### Fixed
- `wave` drew a stray vertical line in its first and last columns: their neighbouring samples wrapped to the other end of the audio.

## [1.33.0] - 2026-12-08

### Added
- Pick the monitor: `#request setmonitor NAME` (an XRandR output, `primary`, or an index from 0, left to right), or `--monitor NAME`, makes `setgeometry` relative to that monitor; `glava --list=monitors` lists them. `setgeometry` also takes percentages of the monitor (or of the screen without one): `setgeometry 0 75% 100% 25%` is a strip along the bottom quarter. GLava follows monitor changes (plugged in, removed, resized), and both requests work live on `--pipe`; `--status-fd` reports `placed` and `monitor` events (upstream #243, #146).

### Changed
- Building needs libXrandr (`libxrandr-dev`, Arch `libxrandr`).

### Fixed
- On NVIDIA, a module run with `--pipe` and another binding (`--pipe --pipe=vscale:float`) failed to compile: the default binding's uniforms were named `_IN__` and `_SET__`, and OpenGL reserves names with `__` (Mesa accepts them). They are `_IN_0` and `_SET_0` now, and a binding name that would hold `__` (starting with `_`, or containing `__`) is refused.
- `setxwintype "desktop"` under KWin: a desktop shell's window that appears after GLava's (plasmashell starting or restarting) no longer hides it; GLava raises itself above it, staying in the desktop layer (upstream #157, #4). `--desktop` on KWin, a normal window kept below, was not affected.

## [1.32.0] - 2026-12-08

### Added
- Image textures for image load/store shaders (OpenGL 4.2): `#request image NAME FORMAT`, or a `layout(binding = N, FORMAT)` image declaration, gives a module window-sized images shared by its passes, with a memory barrier between passes. Modules written for upstream's patched builds, such as NCS_Spectrum_GLava, run unmodified.

### Changed
- About 15% less CPU per instance: the FFT's window, the frame averaging's weights and the band levels' window are computed once instead of a cosine per sample every frame (10% to 8.6% of a core for bars at 60 FPS on a GTX 960). The output is the same.

### Fixed
- `timecycle 0`, which upstream modules use for a clock that never wraps, was refused since 1.29.0; it is accepted again and means just that.
- The man page and `--help` said `setaccelfft` runs the FFT on the GPU; it moves only the gravity and averaging steps there.

## [1.31.0] - 2026-12-08

### Added
- `COLOR_MODE DRIFT`: every bar one color, easing to a new vivid random color each `PALETTE_PERIOD`; `DRIFT_STOPS 1` drifts between the `PALETTE` colors in a shuffled order instead (each once a round, never the same twice in a row). Instances with the same period drift alike, and a reload goes on from the same color. A `bars-drift` preset shows it.
- `setautogain LEVEL` scales the captured audio so its peak follows LEVEL (0 to 1; off by default), for every module: a quiet track is raised and a loud one lowered, holding through silence. `setautogainattack` and `setautogainrelease` set how fast the gain falls and rises (0.1 s and 4 s). All three also apply live on the `--pipe` input.

## [1.30.0] - 2026-12-08

### Fixed
- With no compositor running (Openbox, KWin with compositing off), the default `setopacity "native"` drew a black window. GLava now copies the wallpaper (`xroot`) when the root window has a wallpaper pixmap, and warns either way.
- On PulseAudio, the default `setsamplerate 22050` moved an idle 48000 Hz device to 44100 Hz, and it stayed there, along with a microphone on the same card (upstream #158: recordings came out pitched up). GLava now captures at the closest rate that divides the device's (24000) and says so. PipeWire, which resamples instead, keeps the rate asked for.

## [1.29.0] - 2026-12-08

### Changed
- A reload that keeps the window (`#reload` or `SIGUSR1`) and then fails to compile is undone instead of ending GLava: the window keeps the running shaders where it was, and the `#request` and `#define` commands sent since the last reload are dropped, so a bad `#define` value is no longer fatal. Requests that applied at once stay. `--status-fd` reports it as a `reload_failed` event after the compiler's errors.

### Added
- `cycles` and `timecycle` uniform sources: how many times `time` has wrapped, and its period, so a shader can follow a clock longer than `timecycle`.

### Fixed
- `CYCLE` and `HUE` colors no longer jump every 60 seconds when `PALETTE_PERIOD` does not divide 60 (25 or 45, say), or go back to the first color on each reload: the `time` clock carries over reloads.

## [1.28.0] - 2026-12-08

### Added
- An Arch Linux package for the fork, `packaging/arch/glava-njhoffman` (PKGBUILD and .SRCINFO), building the newest release's tarball; `just pkgbuild VERSION` moves it to a published release. It disables the OBS plugin (arch-meson would otherwise require libobs) and leaves stripping to makepkg, so the `-debug` package keeps the symbols.

### Fixed
- A `--pipe` `#request` kept for the next reload is checked against the limits `rc.glsl` has, so a bad one is ignored with a warning instead of ending glava at `#reload`. Before, these ended it: `setbg #ff0000`, applied at once but rejected at the reload because of its `#`; a module that does not exist; an empty title; `setbufsize` too small for the sample size; `uniform`, `transform` and `nativeonly`, which only work inside a module. `setbg` in `rc.glsl` and `-r` accepts a leading `#` too.
- A soft reload no longer leaks an X pixmap, the window icon, each time.
- A `--pipe=background` color survives a reload.
- Several `#request addxwinstate` lines on the pipe are all kept for the reload, not only the last.
- `examples/gallery.sh --preview` no longer exits silently when it finds no installed shaders.

## [1.27.0] - 2026-12-08

### Added
- Shaders can follow the music's level: the `bass`, `mid` and `high` uniforms (0 to 1, each band against its own recent peak, so a quiet track moves as much as a loud one) and `beat` (1 on a beat, fading), computed once a frame only when a shader asks for one.
- `BEAT_FLASH` in every module flashes its colors toward white on each beat, and `radial`'s `BASS_PULSE` grows its center with the bass. Both default to 0, so the installed looks are unchanged.

### Fixed
- A one-color palette (the default for `wave` and `circle`, or any `-D PALETTE` with one color) failed to compile on NVIDIA's driver since 1.24.0, which rejects an array index it can prove out of bounds even on a path never taken.

## [1.26.0] - 2026-12-08

### Changed
- `#request` on the `--pipe` input takes every request: one that cannot change live (`mod`, `setopacity`, `setsamplerate`, ...) is checked and kept for the next reload, as `-r` is, so `#request mod radial` then `#reload` switches the module in the same window. An unknown request is reported as one.

## [1.25.0] - 2026-12-08

### Added
- A preset gallery: `presets/` has fifteen small examples of GLava's settings (every module, palettes, GLSL colors, sizes that follow the window, smoothing, piped colors, a translucent window, a two-pass module of your own), installed to `share/glava/presets`. `examples/gallery.sh` (`just gallery`) browses them with fzf: the preview shows what each demonstrates and its settings against the installed defaults, Enter runs it in its own window with its own configuration directory, and ctrl-s switches to a generated test signal for a silent machine.

## [1.24.0] - 2026-12-05

### Added
- Palettes: the installed modules take their colors from `PALETTE` (one to eight colors) as `COLOR_MODE` says: `HEIGHT` (a gradient along each bar, as before), `SPECTRUM` (by frequency), `LEVEL` (by bar height), `CYCLE` (one color moving through the palette) or `HUE` (the gradient's hue turning), with `PALETTE_PERIOD` for the last two. Plain `#define`s, so `-D`, a settings file or `#define` on the pipe pick a look; the defaults look as before. `util/palette.glsl` offers the same to your own modules.

## [1.23.0] - 2026-12-05

### Added
- Commands on the `--pipe` input: `#request NAME ARGS` applies `setgeometry` (moving and resizing the window), `setbg`, `setidle`, `setidlehide`, `setchannel`, `setprintframes`, `setfullscreencheck`, `setforcegeometry` or `setforceraised` to the running GLava, and a reload keeps it. A bad command is reported and ignored.
- `#define NAME VALUE` on the `--pipe` input sets a `#define` from the next reload on (like `-D`), and `#reload` reloads like `SIGUSR1`.

### Changed
- A reload (`SIGUSR1` or `#reload`) keeps the window, its OpenGL context and the audio input, and only recompiles the configuration and shaders: a few frames instead of a new window. A new window is made only when the settings that make it changed (opacity, window type and states, title, GL version, swap interval, click-through, window hints), and the audio restarts only when its settings changed.

## [1.22.0] - 2026-12-05

### Added
- `--status-fd=N`: events as JSON lines on a descriptor the caller opened, for programs that run GLava: `ready` (window id and geometry, again after a reload), `error` (shader or config, with file, line and message), `audio` (source opened or waiting), `reload` and `exit` (status). Standard output and error do not change.
- GitHub releases carry a source tarball, `glava-X.Y.Z.tar.gz`, and its `.sha256`: built by CI from the tag, checked to build without git and to report its version (`just dist` makes the same file locally).
- `--strict`: with `--check`, a `--define` that matches no `#define` is an error (exit 2), not only a warning.

### Fixed
- A shader link failure names the stage file instead of a GL program number.
- `--check` under Xvfb (or any offscreen window) no longer warns of no GLX swap control: an offscreen window sets no swap interval.
- The man page said `--check` exits 1 on errors; it exits 2.

## [1.21.0] - 2026-12-05

### Changed
- A piped binding (`--pipe=NAME`) keeps its default until the first value for it arrives; it read 0 (black, or a zero setting) until then.

### Removed
- glava-config, upstream's GTK configuration tool, which had been off by default and unbuilt since upstream disabled it, and its meson options (`config-tool`, `lua_install_dir`, `lua_version`, `lua_implementation`).

### Fixed
- The render test suite no longer hangs until its 900 s limit now and then (CI's ASan jobs): an Xvfb left behind by a timed-out test held bats's output stream open.

## [1.20.0] - 2026-12-05

### Added
- `examples/`: driver scripts for `--pipe` and presets: pywal colors, a color per MPD album, the same bar height at any volume (`amplify` follows the sink volume), and switching every running GLava between configuration directories.
- A systemd user unit, `glava.service` (`systemctl --user enable --now glava.service`), that runs `glava -d` in the graphical session and restarts it when it fails but not on a configuration error; and an autostart entry, `share/glava/glava.desktop`, to copy to `~/.config/autostart/`.

## [1.19.0] - 2026-12-05

### Added
- The installed modules' numeric settings (sizes, amplification, gradients, rotation, offsets) can change while glava runs: each is a `--pipe` binding named after the setting in lower case (`--pipe=amplify:float`, then `amplify = 600` on standard input). `glava --list=defines -m MODULE` shows them. A `rc.glsl` or module settings file copied before keeps its plain values.

### Changed
- libglava.so is private to GLava: it installs into `lib/<triplet>/glava/`, found through RUNPATH, and `glava.h` is no longer installed. A `libglava.so` left in the library directory by an earlier install is unused and can be deleted (`just release` and provision's recipe remove it).

### Removed
- GLFFT, a GPU FFT library that was built but never used (the FFT runs on the CPU), and its compute shaders in `util/`. Building GLava no longer needs a C++ compiler.

### Fixed
- A `--pipe` binding whose default is a bare decimal (`#define W @w:4.5`) works when piped: the `.` ended the binding and left `.5` behind as GLSL, a compile error.

## [1.18.1] - 2026-12-05

### Fixed
- `setswap` works with the GLFW backend (`-b glfw`): it was applied before the window's context existed, and GLFW ignored it. GLFW's errors are now printed instead of passing silently.

## [1.18.0] - 2026-12-05

### Added
- The compatibility `Makefile` takes `PREFIX=` (default `/usr`).
- `glava --list=defines -m MODULE` lists a module's settings (each `#define` in its settings file with its value and the comment above it), and `-D` completes their names in zsh, bash and fish.

### Changed
- `setprintframes` is off by default: GLava no longer prints an FPS line every second unless asked (`-r 'setprintframes true'`). A user `rc.glsl` copied before keeps its own setting.

### Fixed
- The help and completion text for `--check` says it exits 2 on errors, as it has since 1.17.0.

## [1.17.1] - 2026-12-05

### Fixed
- The background color (`setbg`, `--pipe=background`) shows with native transparency: the modules' last stage replaced it with their own transparent pixels, so it never appeared behind any stock module.

## [1.17.0] - 2026-12-05

### Fixed
- Click-through no longer reads an uninitialized window id when the window's parent cannot be queried.
- The edge smoothing in circle, graph and wave reads all eight neighbouring pixels; it read two of them twice and two never, which blurred to one side.
- A module directory without `1.frag` is an error instead of an empty window, a stage file past a gap in the numbering gets a warning naming the missing stage, and stage files may be symlinks.
- Shader directives match their whole name (`#req` was taken for `#request`), a lone `#` line is accepted as in GLSL, and errors in a directive name its own line instead of the next.
- A request's number has to be a number: `setframerate sixty` (which meant unlimited) and `setbufsize 12abc` are errors that name the request and the value.
- `setfullscreencheck` no longer silences every X error for the rest of the run: it ignores errors only from its own reads of the active window.
- `setprintframes` reports appear each second when glava's output goes to a file or a pipe; they used to come all at once when glava exited.

### Changed
- Configuration errors exit with status 2: an unknown or malformed option, a bad request or request value, a missing module, entry or include file, or a shader that does not compile (`--check` too). Failures that may pass on another try (no X display, no audio server) still exit 1, so a supervisor can restart on 1 and report 2 instead of retrying (`EXIT STATUS` in `glava(1)`).
- The README matches the code: `meson setup`, OpenGL 3.3 as the requirement, and a user directory may hold only the files you change.
- The comments in the stock configuration describe what the settings do: `setsource` takes a PulseAudio source (and a named one stays put), `setsamplerate` matters for the FIFO backend, and circle's and radial's smoothing work with every opacity.

### Added
- `--pipe=background` sets the window's background color from standard input, as `setbg` does, so it can change without a restart (`echo 'background = #10101880' | glava --pipe=background`).

## [1.16.6] - 2026-12-05

### Fixed
- With `setavgframes 1`, frames between audio updates no longer show the FFT of the previous FFT, and no frame runs the FFT on the CPU without new audio.
- OBS plugin: GLava gets a valid argument list, a source whose GLava failed to start no longer crashes OBS when resized, and the debug line on every settings change is gone.
- An argument that is not an option is an error instead of being ignored: `glava radial` hints at `-m radial`, and `glava --pipe fg` (which bound `_` and ignored `fg`) at `--pipe=fg`.
- `--copy-config` copies from a shader directory made of links (stow, Nix), which copied nothing, and replaces a module link left by an older install instead of keeping it dangling.
- An `#include` with `@` or `:` no longer changes where the rest of the file's includes are looked up: a plain `#include` after `#include "@bars.glsl"` looked in the install path instead of next to the file.
- Directives in a `/* */` comment are commented out: commenting out a block of `#request` lines used to leave them running.
- A `set` request given with `-r` wins over the module's shader files too: `-r 'setavgframes 5'` used to lose to `smooth_parameters.glsl`, which is read after it.
- The FIFO audio backend reopens its FIFO after a read error instead of ending the process (which also ended OBS with the GLava source).
- `--copy-config` follows your umask and copies files without the execute bit (they were always 0755).
- Without an X server, or when the window or GL context cannot be made, glava exits with status 1 instead of aborting with a core dump.
- An empty `--config-dir` is an error instead of meaning the root directory.
- `setsmoothratio` takes 1 or more: below 1 the `smooth` transform wrote past its buffer, and it no longer makes its first value NaN.
- "Failed to detect the desktop environment!" ends with a newline, so the next message starts on its own line.
- The window icon is unmapped after use (each `SIGUSR1` reload kept another mapping) and checked against its file size, so a truncated `glava.bmp` is refused instead of read past its end.
- `--check` with a broken shader in a configuration's `util/` reports that shader instead of aborting with "invalid value while loading shader source", and compile errors no longer end with a NUL byte.
- On a display without GLX, glava says so instead of a version mismatch with garbage numbers, and the GLX 1.4 check compares the version the right way round.
- The man page describes `-d` the way it works: the window manager presets run after `rc.glsl` and override its window type, click-through and decoration requests; only `-r` overrides them.
- Frames keep coming when the wall clock steps back (NTP, resume, `date -s`) with `setframerate`: the frame limiter used the wall clock and could sleep for the size of the step.
- `setavgframes` takes 1 to 16 (each frame is a texture sampler; more did not link), and `#expand` no longer overflows its buffer: a large value in smooth_parameters.glsl was a heap overflow.
- `setopacity xroot` no longer ends glava with BadMatch when the window reaches past the screen's edge: the part over the screen is copied and the rest is black.
- `-d` no longer exits with BadWindow when the window manager crashed or was replaced and left its `_NET_SUPPORTING_WM_CHECK` property naming a window that is gone: that counts as no window manager.
- A `transform` request outside a module (`-r 'transform audio_l fft'`) is an error instead of a segfault.
- GLava loads `libGL.so.1`, which runtime packages ship, instead of only `libGL.so`, which on Debian and Ubuntu comes only with `libgl-dev`: without it glava failed with "Failed to load GLX functions".

## [1.16.5] - 2026-12-05

### Changed
- PulseAudio capture uses the asynchronous API. A source named with `setsource` stays when the default output changes (`auto` still follows it). When the source or the sound server goes away (unplugged, renamed, a PulseAudio or PipeWire restart), glava shows silence and reads it again once it is back, instead of exiting.

### Fixed
- `setsource auto` could crash at startup: the default-sink lookup freed its mainloop from inside that loop's own callback. A server without a default sink no longer crashes it either.

## [1.16.4] - 2026-12-05

### Changed
- FIFO audio (`-a fifo`, MPD) has the same level as PulseAudio's: s16 samples now map to -1.0 to 1.0 instead of -0.5 to 0.5, so modules draw twice as tall as before on it. A configuration that raised its gain to make up for this can lower it again.
- Release builds no longer install the internal `test` module and `test_rc.glsl` (used only by debug builds' `--run-tests`), so `--list=modules`, completions and `--copy-config` stop offering `test`. An older install keeps its copy: remove `<shader dir>/test` and `test_rc.glsl` by hand.

### Fixed
- `--pipe` is read while glava is hidden by `setidlehide`, paused for a fullscreen window or minimized: the writer's pipe no longer fills until its writes block, and stale lines are no longer applied all at once when drawing resumes.

## [1.16.3] - 2026-12-05

### Fixed
- `-e` with a file that no shader directory has says so and lists the directories searched, instead of "No module was selected".
- Desktop mode (`-d`) with a short `--config-dir`, or a config directory made without `--copy-config`, no longer aborts with "Failed to load default presets": the presets path was cut short, and `env_default.glsl` is now also looked for in the install path.
- `--copy-config` creates missing parent directories, as on a new account without `~/.config`, instead of failing with "No such file or directory".
- `GLAVA_BENCH` stopped before its warmup ended reports a wall time and CPU of 0, instead of the system uptime and lifetime CPU.
- A SIGUSR1 reload keeps the `--pipe` values sent before it, instead of showing the defaults until the writer sends again.
- A reload without an EWMH window manager no longer waits `GLAVA_WM_WAIT` (5 s) again: only the first window waits for one.
- The installed man page names the build's shader directory (such as `~/.local/etc/xdg/glava`) instead of always `/etc/xdg/glava`, which does not exist for installs outside `/usr`; `docs/configuration.md` says the directory follows the prefix and that `glava -h` shows it.
- `-Dglx=false` without `-Dglfw=true` stops at configure time, instead of building a glava that cannot open a window.

## [1.16.2] - 2026-12-05

### Changed
- Install directories follow `--prefix`: shaders go to `<prefix>/etc/xdg/glava` (still `/etc/xdg/glava` for `/usr`), resources to `<datadir>/glava`, the OBS plugin to `<libdir>/obs-plugins` (on Debian and Ubuntu `/usr/lib/x86_64-linux-gnu/obs-plugins`, where their OBS looks). A `/usr/local` install no longer writes into `/etc/xdg` and `/usr/share`; the `-D...install_dir` options still override.

### Fixed
- SIGTERM, Ctrl-C and SIGUSR1 are no longer lost while glava waits for a window manager, compiles shaders or reloads: the request is kept and applied as soon as the renderer exists, and the wait stops at once. A second Ctrl-C or TERM more than a second after the first ends a shutdown that hangs; one sooner (`timeout` and systemd deliver TERM twice) is ignored. The signal messages go to stderr, keeping stdout for `--print-window`.
- A `SIGUSR1` reload could abort with "XOpenDisplay(): could not establish connection" on an X server that resets when its last client leaves (Xvfb, a bare Xorg): GLava keeps a connection open across the reload.
- `--print-window`: standard output carries only window ids; `-v` lines, `setprintframes` counts and audio errors go to standard error. A `SIGUSR1` reload prints the new window's id (now documented).
- The user configuration directory follows the XDG spec: an empty or relative `XDG_CONFIG_HOME` is ignored (it read `/glava`, or a path relative to the working directory), and without `HOME` the home directory comes from the user database instead of `/home/.config/glava`.
- The `time` uniform counts seconds, as `timecycle` documents, instead of frames: at 60 FPS it wrapped every second and ran at a different speed with `setframerate` or vsync. `timecycle` must be more than 0.
- `--pipe` values must parse whole: a bad or short value (`fg = red`, `fg = 1,1`) is reported and ignored, where it used to set the uniform from the parts that parsed and whatever an earlier line (of any binding) left; integers are range checked; a line longer than 127 characters is ignored instead of applied cut; CRLF line ends and tabs around `=` work.

## [1.16.1] - 2026-12-04

### Fixed
- An installed glava outside `/usr` starts: the binary and the OBS plugin carry a RUNPATH to the install's library directory, so `just install` into `~/.local` (or any other prefix) no longer fails with "libglava.so: cannot open shared object file".
- `setsamplesize`, `setbufsize`, `setsamplerate`, `setavgframes` and `setbufscale` are range checked: a read larger than the buffer (`setsamplesize 65536`, `setbufsize 128`) segfaulted, and zero divided by zero or spun; they now stop with an error naming the limit.
- A directory where a shader source belongs (`#include "dir"`, `-e dir`, an `rc.glsl` that is a directory) stops with "Is a directory" instead of a segfault, and loading a module's shaders no longer leaks a file descriptor per stage.
- FIFO input: a FIFO that does not exist yet (MPD not started) is waited for, showing silence, instead of glava exiting; a source that is not a FIFO (`-s /dev/null`, a regular file) is refused at startup instead of running a core at 100%.
- `--pipe`: a writer that keeps the pipe full (`yes 'fg = #fff' | glava --pipe=fg`) no longer stops frames from drawing and SIGTERM from working; each frame reads at most 4 KiB and leaves the rest for the next.

### Added
- `docs/configuration.md`: the upstream wiki's configuration guide, updated for this fork (configuration directories and their fallback to the installed shaders, sizes that follow the window, piping values, and a module example that compiles with the current shaders); the README links it instead of the upstream wiki.

## [1.16.0] - 2026-12-04

### Added
- `setreference HEIGHT`: the window height module sizes are written for. The pixel sizes in the module settings (bar width and gap, radius, line width, amplify, gradient) are now written as `PX(...)`, which scales them by the window's height over `HEIGHT`, so one configuration looks the same on a 1080p and a 1440p monitor. The default, 0, keeps them in pixels; configurations copied before this keep their plain numbers.

### Fixed
- `libglava.so` no longer needs an executable stack when built with GCC 14 or later (nested-function trampolines go on the heap), so glibc 2.41+ can `dlopen` it (the OBS plugin failed to load with "cannot enable executable stack") and hardened kernels load it. The linker warning is gone too.

## [1.15.0] - 2026-12-04

### Added
- `XDG_CONFIG_DIRS` (upstream #140): GLava looks for `glava/rc.glsl` in each entry (default `/etc/xdg`), in order, after the user directory and before the installed shaders, which stay the defaults for everything else. A system configuration in one of them needs only the files it changes. `--list` shows their modules; `-C` copies the first one.
- `setidlehide BOOL`: while rendering is paused on silence (`setidle`), show only the background color, transparent with native opacity, so a desktop visualizer disappears when nothing plays and comes back with the sound (upstream #177). The window is cleared, not unmapped, so tiling window managers do not re-tile.

### Changed
- README: a fork note with this fork's issue tracker, the window manager table in words instead of images from a host that no longer resolves, qtile and dwm rows (upstream #241, #212), and the NVIDIA hybrid-graphics workaround (upstream #165).
- README lists build dependencies by distribution, taken from the package lists CI installs on Debian/Ubuntu and Arch; the Debian Lua runtime is `liblua5.3-0` (upstream PR #259) and the unused Xcomposite is gone.
- README documents `ninja -C build uninstall` (upstream #239), and `just uninstall` removes the `~/.local` install.

### Fixed
- The compatibility `Makefile` no longer deletes `build/`: it builds in its own `build-make/` directory, writes nothing on a dry run (it left `build_state` in the source tree), sets the build up again only when its options change, and works under a POSIX `/bin/sh`.
- A configuration directory with only an `rc.glsl` works: module configs (`:bars.glsl`), `smooth_parameters.glsl` and `util/` missing from it come from the installed defaults, instead of failing to compile until `--copy-config` filled it. Files that are there still take precedence.
- `--help` fits in 80 columns for installed builds: the configuration and defaults paths are on separate lines, with `$HOME` shown as `~`.

## [1.14.0] - 2026-12-04

### Added
- `-D`/`--define NAME=VALUE` (repeatable): override a module setting without copying shader files. Every `#define NAME` in the module, its installed and user settings and what they include takes the value, which is written as in the file, colors such as `#3366b2` and `@bind` defaults included. A repeated name takes its last value; a name that nothing defines prints a warning (upstream #254).
- `setlatency MS`: the PulseAudio capture fragment. GLava asked for one read at a time (about 6 ms), which makes PipeWire shorten its period for every stream; `setlatency 25` replaces `PULSE_LATENCY_MSEC`. The default, 0, keeps the old behavior.
- `--config-dir DIR`: the user configuration directory (shader lookup, `--copy-config`, `--list`) instead of `$XDG_CONFIG_HOME/glava`, without moving other programs' files the way changing `XDG_CONFIG_HOME` does (PulseAudio's cookie).
- `--print-window`: print the window's X id (`0x...`) on stdout once it is mapped, after GLava's own stacking, so a caller can restack or embed it without searching for its title and racing GLava's lowering. `setxwintype "!"` (documented with it) leaves the stacking to the caller.

### Changed
- `--help`: the usage line wraps by width instead of after `-e`, so new options keep it within 80 columns.

## [1.13.0] - 2026-12-04

### Added
- `--check`: resolve the configuration, compile every shader of the module on an offscreen window and exit, 0 when everything compiles, 1 otherwise, with each error's file and line for every failing stage. No window is shown, no window manager is waited for, and no audio is opened, so a caller can validate a module, its defines and requests in about a second.
- `setchannel left|right|mono|both`: show one captured channel (or their average) on both sides, for a visualizer that follows one speaker, without a PulseAudio remap source per channel. Modules keep their two-channel layout, unlike `setmirror`.

### Fixed
- The shipped modules no longer print three "transform ... deprecated" warnings on every start: they requested `window`, `gravity` and `avg` explicitly, which `fft` has implied for a while.

## [1.12.1] - 2026-12-04

### Fixed
- `--pipe`: lines written together (or before the first frame) were read one per new write, so all but the first waited, possibly forever; every complete line is now applied in the frame it arrives, the last value per name winning.
- `--pipe`: a value reached only the module's first shader stage; a binding used in a later stage never changed.
- `--pipe`: a line longer than 127 characters is reported instead of being cut silently.
- `--pipe`: `fg = ...` set the first binding whose name starts with `fg` (`fg2` when listed first); names now match whole. A line with only a value sets the binding `_`, as documented, instead of the first binding.

## [1.12.0] - 2026-12-04

### Added
- `setidle SECONDS` (default 3): once the input has been silent (below about -80 dBFS) that long, GLava stops rendering until sound returns (within 50 ms), redrawing only when its window is resized, moved, exposed or the wallpaper changes. A paused MPD or no playing audio dropped from about 14% CPU to 0% (upstream #189, #180; the closed PRs #48 and #49 polled `pacmd` for this). `setidle 0` keeps rendering. With `-v`, GLava prints when it pauses and resumes.

### Changed
- **Breaking for build scripts:** meson options renamed as in upstream PR #202: `disable_glx` is now `glx` (default true), `enable_glfw` is `glfw`, `disable_config` is `config-tool` (default false), and `disable_obs` is the feature option `obs` (default `auto`: the plugin is built when libobs is installed; `-Dobs=disabled` skips it, `-Dobs=enabled` requires it). Existing build directories must be recreated (`rm -rf build && meson setup build ...`); the Justfile does this for its own.
- Dependencies are found through pkg-config (`libpulse`, `x11`, `xext`, `xrender`, `glfw3`, `libobs`, `gl`), and `dl`/`m` are optional, which helps non-glibc systems (upstream #170, #252). libglava exports only its public API (hidden symbol visibility). meson 0.56 or newer is required.

### Fixed
- `-Dglfw=true` builds again: the GLFW backend included `glad/glad.h`, which exists only after `-Dglad=true` regenerates GLAD.
- `--pipe` stops reading stdin once it is closed instead of polling it every frame.
- `xroot` transparency copied the desktop background on every frame after the first wallpaper change; it copies it once per change.
- bars with `setopacity "native"`: colors are premultiplied by their alpha, as in graph, circle and radial, so a compositor shows transparent colors transparent instead of tying the alpha to the brightness (upstream #198). The `USE_ALPHA` option in bars.glsl is removed; copies of it in user configs are ignored.

## [1.11.3] - 2026-12-04

### Fixed
- A `--pipe` binding in parentheses, such as `#define C1 (@fg:#3366b2)` for a gradient, failed to compile when the binding was piped: the character after the binding (the `)`, or the line break) was dropped (upstream #227).
- `bars` left a gap of about one bar at both window edges: the outermost bars were indexed outside the spectrum and dropped (upstream #215, #200). Only the width that does not fill a whole bar remains, split over both edges.

## [1.11.2] - 2026-12-04

### Fixed
- Memory, a file descriptor and a shader object leaked for each disabled shader stage (`#error __disablestage`), and the `__disablestage` check compared only its first 8 characters. Request buffers, stage uniform arrays and the argument lists leaked too. The ASan tests now fail on any leak.

## [1.11.1] - 2026-12-04

### Fixed
- Modules in the user directory loaded only when the user directory also had an `rc.glsl`, although `--list=modules` and the completions offered them; glava now takes a module from the user directory, then the system one. `-v` prints the directory a module was loaded from.

## [1.11.0] - 2026-12-04

### Added
- `-s, --source=SOURCE` selects the audio source (a PulseAudio source, or the FIFO's path with `-a fifo`), the same as `-r 'setsource "SOURCE"'` (upstream #210, #211). zsh, bash and fish complete it with `auto`, PulseAudio's sources and file paths.

### Fixed
- `--copy-config` copied the window manager presets (`env_<WM>.glsl`), which glava only ever reads from the system directory, so editing the copies had no effect; they are no longer copied (`env_default.glsl` still is).
- An unknown module (`-m nosuch`, or a misspelled `#request mod`) opened an empty window and printed a message without a newline; it is now an error that points at `--list=modules`.

## [1.10.3] - 2026-12-04

### Fixed
- The built-in pixel test (`--run-tests`, debug builds) failed with BadMatch on NVIDIA and under Xvfb: offscreen rendering created a GLX pixmap at the screen's depth for a 32-bit visual. Offscreen rendering (test mode, the OBS source) now uses the unmapped window as its drawable and renders into its framebuffer object as before.

### Added
- `tests/render.bats` runs the pixel test, so CI checks rendered output, not only that frames are drawn.

## [1.10.2] - 2026-12-04

### Fixed
- Builds outside a git checkout (release tarballs, shallow clones without tags) had an empty version; they now take it from the new `VERSION` file.
- On an X server with no other clients (Xvfb, a bare X session), glava could fail to connect right after the window manager wait: closing the wait's connection made the server reset. The connection now stays open until the window backend has its own.

## [1.10.1] - 2026-12-04

### Added
- Continuous integration (GitHub Actions): builds and runs the whole test suite, rendering included (Xvfb, software GL), with gcc and clang on Ubuntu 24.04 and gcc on Arch Linux, plus the AddressSanitizer tests. `tools/ci.sh` runs the same steps in a local container.

### Fixed
- Building with clang failed: `-std=c++11` was passed to C files (gcc only warned).
- The build needed the Xcomposite headers, which nothing used.
- The render tests depended on an audio server or an existing `/tmp/mpd.fifo`; they now read silence from their own FIFO.
- Help and `--list=audio` listed the audio backends in an order that depended on the compiler; the default now comes first.
- Clang warnings in `glava.c` and `render.c` (unused variables, `SHADER_INSTALL_PATH` redefined in standalone builds).

## [1.10.0] - 2026-12-04

### Fixed
- glava hung forever at startup without an EWMH window manager (a bare X session, Xvfb); it now waits at most `GLAVA_WM_WAIT` seconds (default 5) and continues with a warning.
- Without a window manager, setting the window icon failed with an X error (BadAtom) and glava exited.
- No usable GLX visual aborted with a core dump; native transparency without an alpha-capable visual now falls back to an opaque window with a warning, and when nothing fits glava says so and exits (upstream #173, #141, #174).

### Added
- `GLAVA_WM_WAIT` environment variable.
- `tests/render.bats` runs on its own Xvfb display (software GL) whenever `xvfb-run` is installed, so rendering is tested by every `just test` without opening windows; `GLAVA_TEST_RENDER=1` uses the real display.

## [1.9.4] - 2026-12-04

### Fixed
- Segfault at startup when the configuration never sets `setxwintype` (the default `rc.glsl` does; a custom entry may not).
- The window icon was read with the wrong row stride, out of bounds for any non-square icon.
- A PulseAudio default sink name longer than 1015 characters overflowed the buffer for its monitor source name.
- Shader header buffers leaked on every shader compile; `--copy-config` could leave a file descriptor open.

## [1.9.3] - 2026-12-04

### Fixed
- A module that declares its own `#version` (as GLSL files usually do) failed with "#version must appear on the first line"; its version and profile are now used (upstream #261).
- `--copy-config` in standalone builds made every module link relative to the wrong directory, so none of them resolved.

### Added
- `tests/render.bats` (with `GLAVA_TEST_RENDER=1`): user modules compile and render.

## [1.9.2] - 2026-12-04

### Fixed
- Crash or heap corruption whenever more than one request is given on the command line, including `-m MODULE` with any `-r` (upstream #150, #147).
- `--version` reported debug builds as "stable".
- FIFO input (`-a fifo`, MPD): audio sent in bursts no longer has silence mixed in between bursts; an update split across reads is assembled instead of mixed with stale data; a writer closing the FIFO no longer makes glava spin at full CPU replaying the last buffer, and a writer that connects later is picked up; glava no longer waits in `open()` for a writer before it can quit.

### Added
- `just test-asan`: builds an AddressSanitizer build and runs `tests/asan.bats` against it.
- `fifo_test`: tests for the FIFO audio backend against a real FIFO, without a window.

## [1.9.1] - 2026-12-04

### Added
- `just release`: builds the release configuration in `build/`, installs it into `~/.local`, and symlinks `~/.local/bin/glava` and `libglava.so` to the build, so a rebuild takes effect without reinstalling.

### Fixed
- `just install` installed into `/etc/xdg` and `/usr/share/glava` when `build/` had been configured before the recipe existed; it now applies the `~/.local` paths on every run.

## [1.9.0] - 2026-12-04

### Added
- Performance benchmarking: `just bench` runs every module with vsync off on a deterministic FIFO signal and records frames per second, frame time percentiles, CPU usage and time to first frame per machine in `bench/results/`; `just bench-compare` checks the newest run against the machine's baseline in `bench/baselines/` and fails on a regression; `just bench-history` shows a metric over time. See `bench/README.md`.
- `GLAVA_BENCH_FRAMES` and `GLAVA_BENCH_WARMUP` environment variables: time a fixed number of frames, print a `GLAVA_BENCH` JSON report and exit.
- Baseline measurements for an NVIDIA GeForce GTX 960 (driver 580.196.07) with an AMD Ryzen 5 1600, plus a repeat run of the same commit used to set the comparison tolerances.

### Fixed
- `just` recipes split quoted arguments (`just run -r 'mod radial'`); they are now passed through unchanged.

## [1.8.0] - 2026-12-04

### Added
- `glava(1)` man page covering every option, every request, modules, files, environment, signals and examples; installed by meson.
- Shell completions for zsh, bash and fish, printed by `glava --completion=SHELL` and installed by meson. Modules, requests (and each request's values, e.g. `-r 'setopacity <Tab>'`), backends, `--pipe` types and entry files are completed from what is actually installed, including your own modules in `~/.config/glava`.
- `glava --list=KIND` prints modules, requests, backends, audio backends, GLSL types, entry files or options, tab-separated, for scripts and completions.
- `--color=auto|always|never` for the help output; `NO_COLOR` and `FORCE_COLOR` are honored.
- A `Justfile` (`just build`, `test`, `lint`, `run`, `install`, `completions`, `man`) and bats test suites for the CLI, completions and man page, also run by `meson test`.

### Changed
- `--help` is rewritten: colored sections (usage, options, backends, examples, config), fits in 80 columns, lists this build's window and audio backends and the available modules, and documents `--stdin`, which was missing.

### Fixed
- `--help` labelled the list of audio backends as window backends ("The BACKEND argument may be any of...").

## [1.7.1] - 2026-12-04

### Fixed
- The `time` shader uniform (`#request uniform "time" time`) now updates; it was bound as the screen size, so GL rejected it and it stayed at 0 (upstream #139).
- No crash on drivers without `GL_NV_texture_barrier`: the core GL 4.5 `glTextureBarrier` is used when available, and the barrier is skipped with a one-time warning when neither exists (upstream PR #143).
- `setswap` (vsync) now works on Mesa drivers (AMDGPU, Intel) that only expose `GLX_MESA_swap_control`; the swap extension is chosen from the GLX extension string, falling back to `GLX_SGI_swap_control` for non-zero intervals (upstream #144).
- A plain `meson setup` no longer fails when libobs is not installed; the OBS plugin is skipped with a message. `-Ddisable_obs=true` still turns it off explicitly (upstream #205).

## [1.7.0] - 2026-12-04

### Fixed
- Builds again with current GCC (verified on GCC 15): `glfft` includes the C and C++ headers it uses (`stdio.h`, `errno.h`, `<stdexcept>`, `<cstdint>`) instead of relying on transitive includes (upstream #162, #179, #213, #228).
- Linking `libglava.so` no longer fails with "multiple definition of glava_abort/glava_return" on GCC 10 and later: `glava.h` now declares them `extern` (upstream #255, #184, #193).

### Added
- `CLAUDE.md` with build, test and layout notes for this fork.
- `TODO.md` tracking known build breakage, cleanup and feature ideas.
- This changelog.
