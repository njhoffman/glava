# Using and configuring GLava

Adapted from the upstream [GLava wiki](https://github.com/jarcode-foss/glava/wiki) (last changed 2019), updated for this
fork. `man glava` lists every option and request; the comments in `rc.glsl` and the module settings files explain each
setting.

## Configuration directories

GLava loads its configuration from the first of these directories that has an `rc.glsl`:

1. the user directory: `~/.config/glava` (`$XDG_CONFIG_HOME/glava`, or `--config-dir DIR`);
2. `glava/` in each `$XDG_CONFIG_DIRS` entry (default `/etc/xdg`), in order;
3. the installed shaders: `<prefix>/etc/xdg/glava`, so `/etc/xdg/glava` for packages, `/usr/local/etc/xdg/glava` or
   `~/.local/etc/xdg/glava` for builds installed elsewhere. The last line of `glava -h` (`defaults:`) shows this
   build's directory; the paths in the table below are for `/etc/xdg/glava`.

The installed shaders are also the defaults for everything a configuration directory leaves out: module settings
files, `smooth_parameters.glsl`, `util/` and the modules themselves. A configuration directory only needs the files it
changes; a lone `rc.glsl` works.

`glava --copy-config` (`-C`) fills the user directory with a complete starting point:

| Name                     | Type     | Source                                | Description
| ---                      | ---      | ---                                   | ---
| `rc.glsl`                | copy     | `/etc/xdg/glava/rc.glsl`              | Global settings
| `smooth_parameters.glsl` | copy     | `/etc/xdg/glava/smooth_parameters.glsl` | Smoothing options
| `env_default.glsl`       | copy     | `/etc/xdg/glava/env_default.glsl`     | Desktop window defaults
| `[module].glsl`          | copy     | `/etc/xdg/glava/[module].glsl`        | Module settings
| `[module]/`, `util/`     | symlink  | `/etc/xdg/glava/[module]/`            | Module sources

Module sources are symlinked, so they follow updates to GLava; copied settings files do not. The per-window-manager
presets (`env_<WM>.glsl`) are always read from the installed shaders.

The modules:

| Name     | Description
| ---      | ---
| `bars`   | Vertical bars, `cava` style
| `radial` | Bars drawn around a circle
| `graph`  | A solid graph of the spectrum
| `wave`   | The raw audio wave
| `circle` | A circle whose radius follows the amplitude
| `vu`     | Left and right VU meters: analog dials or LED ladders
| `waterfall` | The spectrum's history scrolling away: a waterfall, or a spectrogram running sideways
| `halo`   | A ring with particles rising off it, bright with the spectrum at their angle, and smoke drifting outward

## The configuration format

The configuration is GLSL, the language GLava's modules are written in. Settings are `#request` directives, which ask
GLava's C code to do something, and `#define` macros, which are parameters for the shaders:

```glsl
#request [name] [arguments]...
#define [name] [value]
```

A `#define` takes all of the text after its name, spaces included, so a value can be GLSL code: several module settings
compute gradients this way. From the command line, `-r 'NAME ARGS'` adds a request after `rc.glsl`, and
`-D NAME=VALUE` replaces a module's `#define` without copying any file.

## Colors

Colors are `vec4` values with components from `0.0` to `1.0`, written `#RRGGBB` or `#RRGGBBAA` (alpha defaults to
`FF`, opaque). GLSL functions work on them, for example a gradient:

```glsl
#define COLOR mix(#3366b2, #a0a0b2, clamp(d / 80, 0, 1))
```

where `d` is the module's distance from the baseline, `mix` interpolates between the two colors and `clamp(..., 0, 1)`
limits the factor. Other useful functions are `dot`, `cross`, `ceil`, `floor`, `distance` and the trigonometric ones
(`asin`, `cosh`, `tan`).

### Palettes

The installed modules take their colors from three settings, so a look needs no GLSL and no program writing colors to
the pipe:

- `PALETTE`: one to eight colors, comma separated, in order.
- `COLOR_MODE`: how the palette is used. `HEIGHT` (the default) is a gradient along each bar; `SPECTRUM` colors each
  bar by its frequency, low to high; `LEVEL` by its height; `CYCLE` gives every bar one color that moves through the
  palette and back to the first; `HUE` turns the hue of the `HEIGHT` gradient through every color; `DRIFT` gives every
  bar one color that eases to a new random one each period: vivid random hues, or with `DRIFT_STOPS` 1 the `PALETTE`
  colors in a shuffled order (each once a round, never the same twice in a row). Instances with the same period
  drift alike. `FLOW` moves `SPECTRUM`'s colors along the bars, once round a period; `PULSE` gives every bar one color,
  from the palette's first with no bass to its last at full bass. `CHANNELS` gives each channel its own half of the
  palette: the left channel the first half and the right the second, so two colors are one each and four are a gradient
  each; where `setmirror` mixes the channels it is `HEIGHT`.
- `PALETTE_PERIOD`: the seconds `CYCLE`, `HUE` and `FLOW` take to come round, and `DRIFT`'s seconds per color (30). Any length runs smoothly, and a reload
  goes on from the same color.
- `BEAT_FLASH`: how far every mode's color flashes toward white on a beat, 0 to 1 (0, off). The flash fades in about a
  tenth of a second.

`radial` and `circle` also grow their center with the bass: `BASS_PULSE` is the pixels the radius gains at full bass (0, still).

`wave` draws one color: `CYCLE`, `HUE`, `DRIFT` and `FLOW` change it over time and `PULSE` with the bass, the other modes show the first color. `circle`'s
line takes the same modes, and also `SPECTRUM` (the palette by angle, the low end at the start of the line) and `LEVEL`
(by how far the line reaches out); its `--pipe` binding is `fg` alone, so a palette of more colors comes from
`-D 'PALETTE=#ff0000, #0000ff'`. `circle`'s `INNER` (the `--pipe` binding `bg`, transparent by default) fills the inside
of the ring.

```bash
$ glava -m bars -D COLOR_MODE=SPECTRUM -D 'PALETTE=#ff0000, #ffff00, #00ff00, #00ffff, #0000ff'
$ glava -m radial -D COLOR_MODE=HUE -D PALETTE_PERIOD=60
$ glava -m bars -D COLOR_MODE=DRIFT -D PALETTE_PERIOD=8
$ glava -m bars -D COLOR_MODE=CHANNELS -D 'PALETTE=#2060ff, #ff4040'
$ glava -m radial -D BEAT_FLASH=0.6 -D 'BASS_PULSE=PX(24)'
```

The same settings work in a module's settings file, and with `#define` lines on the `--pipe` input followed by
`#reload`. The installed palettes' first two colors are the `--pipe` bindings `fg` and `fg2` (`PALETTE @fg:#3366b2,
@fg2:(@fg:#a0a0b2)`): a piped `fg` alone draws one color, `fg` and `fg2` a two-color palette, in every mode. A
`PALETTE` of your own binds nothing unless it writes `@fg:` and `@fg2:` itself, so a piped `fg` is then unused. A settings file copied before 1.24.0 sets `COLOR`
itself and keeps its own colors; copy it again (`glava -C`) or change its `COLOR` to the installed one to use palettes.
`util/palette.glsl` holds the code, for your own modules: define the three settings, include it, and call
`palette_color(height, spectrum, level)` with each from 0 to 1.

## Smoothing

`smooth_parameters.glsl` shapes the spectrum that `bars`, `graph`, `radial`, `circle` and `halo` draw. Its `#define`s
work with `-D` like a module's (`glava help SAMPLE_RANGE` explains one):

- `SAMPLE_RANGE` (0.9): how much of the spectrum is shown. 1.0 is all of it, up to half of `setsamplerate`; lower values
  leave out the highest frequencies.
- `SAMPLE_SCALE` (8): how the frequencies are spread. Lower values give the bass more room.
- `SAMPLE_LOW_HZ` and `SAMPLE_HIGH_HZ` (0, no limit): the lowest and highest frequency to show, in Hz.
  `-D SAMPLE_LOW_HZ=40 -D SAMPLE_HIGH_HZ=5000` shows 40 Hz to 5 kHz, spread by `SAMPLE_SCALE`. With a highest frequency
  `SAMPLE_RANGE` is not used; without one the spectrum still ends where it says (about 3.2 kHz as installed).
- `SAMPLE_MODE`: what a bar shows of the range it covers. `average` (the default) is smooth, `maximum` keeps the peaks and
  is jagged, `hybrid` mixes both, with `SAMPLE_HYBRID_WEIGHT` (0.65) as the share of the average.
- `ROUND_FORMULA`: how the values around a bar are weighted: `sinusoidal` (the default), `circular` (rounder) or `linear`.

`setsmoothfactor` (0.025 of the width) is how wide that range is, `setgravitystep` how fast bars fall, and `setavgframes`
how many frames are averaged.

## Layouts

`bars` and `graph` draw each channel on its own half of the window, the left channel on the left. `bars`'
`DIRECTION 0` (the default) puts the low frequencies in the middle and the highs at the edges;
`DIRECTION 1` puts the lows at the edges. `INVERT` swaps the channels in `bars`; `setmirror` in `rc.glsl` shows one
channel (or both mixed) on both halves; with it, `bars` and `graph` draw one spectrum across the window, lows on the
left (highs with `bars`' `DIRECTION 1` or `graph`'s `DIRECTION -1`; `DISABLE_MONO 1` keeps the halves). `wave`'s `CHANNEL` is `LEFT` (the default), `RIGHT` or `MIX`,
and its `BRIGHTEN` (0.02) lightens the color with each pixel from the center line (0 keeps it); `circle` takes
`radial`'s `CENTER_OFFSET_X`, `CENTER_OFFSET_Y` (pixels; positive values move the center left and down) and
`BASS_PULSE`. `wave`'s `CHANNEL` picks among the channels captured; `setchannel` in `rc.glsl` chooses what is captured
for every module.

`MIRROR_YX 1` turns `bars`, `graph` and `wave` on their side: they run along the window's height, `bars` and `graph`
growing from its left edge (`bars`' `FLIP 1` and `graph`'s `INVERT 1` grow them from the right edge instead) and the
wave down the middle. With `setmonitor` and a
percentage geometry, a vertical module stays along a monitor's edge:

```glsl
#request setmonitor "primary"
#request setgeometry 92% 0 8% 100%   /* along the primary monitor's right edge */
```

Gallery presets (`glava-gallery`) show them: `bars-outward`, `bars-mono`, `bars-hanging`,
`bars-vertical`, `graph-vertical`, `wave-vertical`, `radial-sunrise` (`CENTER_OFFSET_Y`).

## Bloom

Every installed module ends with a glow around what it draws: `BLOOM` is its strength in percent (a whole number, since
the shader tests it with `#if`; 0 skips the pass, the default except in `halo`, where it is 40), `BLOOM_RADIUS` how far it reaches (pixels, `PX`), and
`BLOOM_REACT` the percent of it that follows the music's level (0 glows steadily, 100 only while the music is loud).
`BLOOM_COLOR` tints the glow by its alpha: `#00ffff` a cyan glow, `#00ffff80` halfway, `vec4(0.0)` (the default) the
colors drawn.
`BLOOM_RADIUS` and `BLOOM_REACT` are `--pipe` bindings (`bloom_radius`, `bloom_react`). It works with every
`setopacity` mode.

## Rings: what fills them, and what comes off them

`halo`, `radial` and `circle` share a set of effects (`util/ringfx.glsl`), all off by default:

- `CENTER` fills the inside of the ring: `ORB` (a glowing ball that swells with the bass and the beat), `RIPPLES` (rings
  sent out from the middle), `WAVE` (the waveform across it), `SCOPE` (the waveform bent round a smaller ring), `MIST`
  (slowly turning smoke that thickens with the bass), `SPARKS` (particles falling toward the middle) or `MINIBARS` (a
  small spectrum). `CENTER_COLOR`, `CENTER_OPACITY` and `CENTER_AMPLIFY` adjust it.
- `BEAT_RING`, a percentage, throws a ring off on each beat.
- `radial` takes `halo`'s particles (`PARTICLES 4` turns them on; `PARTICLE_LIFT` starts them between the ring, 0, and
  the bars' tips, 1) and smoke (`SMOKE`).
- `halo`'s `RING_AMPLIFY PX(150)` turns its ring into the `circle` module's line, pushed out by the spectrum, with the
  particles rising from it.

`BASS_SWELL` makes `bars`, `graph`, `wave`, `radial` and `circle` draw taller with the bass and sends `halo`'s and
`radial`'s particles further (0.5 is half again at full bass); `BASS_PULSE` grows the ring itself. Gallery presets to
start from: `halo-nova`, `halo-circle-mist`, `radial-inferno`, `radial-embers`, `circle-wave`.

## VU meters

The `vu` module shows two VU meters, the left channel and the right, side by side (above each other in a window
taller than it is wide). `STYLE NEEDLE` draws analog dials with a red zone above 0 VU and a peak lamp that lights
while the held peak is at or over `PEAK_LAMP` dBFS; `STYLE LEDS` draws segmented ladders from `LED_FLOOR` to +3 VU,
colored along `PALETTE` (green to red by default), with the held peak as one lit segment (`FLIP 1` runs them the
other way). `LAYOUT` is `AUTO` (dials side by side in a wide window, else stacked; LED ladders the other way, so they
run the window's length), `SIDE` or `STACK`; with `setmirror`'s
mono there is one meter (`DISABLE_MONO 1` keeps two). `PEAK_NEEDLE 1` adds a thin needle at the held peak. `VU_REFERENCE` is the level
in dBFS that reads 0 VU (-18, the usual alignment for digital audio; lower it for quiet sources). `PALETTE`,
`COLOR_MODE` and `BEAT_FLASH` color the LEDs; the needle style takes its fixed colors (`FACE`, `SCALE_COLOR`,
`RED_ZONE`, `NEEDLE_COLOR`, `PEAK_COLOR`), any of which can be `palette_color(0.0, 0.0, 0.0)`. The meters read the
level captured: `setautogain` scales what the other modules draw, not them.

## Waterfall

The `waterfall` module keeps the spectrum's history: each moment is a row, colored by how loud each frequency was
(`GAIN` brightens it, and levels up to `LEVEL_FLOOR` percent stay transparent), and the rows move on at `SCROLL_SPEED`
pixels a second whatever the frame rate. They fall from the top; `FLIP 1` has them rise from the bottom, and
`MIRROR_YX 1` makes it a spectrogram, time running along the window and the low frequencies at the bottom.
`DIRECTION 1` swaps the low and high ends, `CHANNEL` picks the channel, and the oldest sound has faded by `FADE` percent
when it leaves. `SAMPLE_LOW_HZ` and `SAMPLE_HIGH_HZ` set the range it shows. While `setidle` pauses rendering in silence
it stands still; `setidle 0` keeps it moving. Resizing the window or reloading starts the history anew. Gallery presets:
`waterfall`, `waterfall-spectrogram`, `waterfall-rising`.

## Monitors and percentages

`setgeometry` takes pixels or percentages of the monitor, and `setmonitor` (or `--monitor`) picks the monitor: an
XRandR output name (`glava --list=monitors`), `primary`, or an index from 0, left to right. Without a monitor, the
position counts from the screen's corner and percentages are of the whole screen.

```glsl
#request setmonitor "primary"
#request setgeometry 0 75% 100% 25%   /* a strip along the bottom quarter of the primary monitor */
```

When a monitor or a percentage is in use, GLava checks the monitors each second and moves the window when they
change: a monitor plugged in or resized puts it back in the same place on that monitor. A monitor that is not there
is a warning, and the window stays where it is (at start: on the whole screen) until it is back.

## Loudness that adapts

Each module's `amplify` is a fixed gain, so a quiet track barely moves the bars and a loud one clips them.
`setautogain LEVEL` (0 to 1; 0, off, by default) scales the captured audio so its peak follows `LEVEL`, for every
module at once. The gain falls within `setautogainattack` seconds (0.1) when the input gets louder and rises within
`setautogainrelease` seconds (4) when it gets quieter; it stays between 0.05 and 20, and holds through silence instead
of rising into the noise between tracks. 0.5 to 0.7 suits the installed modules; `amplify` still tunes each module.
The three apply at once on the `--pipe` input too (`#request setautogain 0` turns it off).

```bash
$ glava -r 'setautogain 0.6'
```

## Sizes that follow the window's height

Module sizes (bar width and gap, radius, line width, amplify, gradient) are written as `PX(value)`: pixels, by default.
With `#request setreference HEIGHT`, they scale by the window's height over `HEIGHT`, so one configuration looks the
same on monitors of different heights. A size overridden with a plain number stays in pixels; write
`-D 'BAR_WIDTH=PX(8)'` to keep it scaling.

## Piping values to GLava

`--pipe[=BIND[:TYPE]]` binds a value read from standard input. Shaders read it with `@BIND` or `@BIND:default`; the
type defaults to `vec4`, a color. Each input line is `BIND = VALUE`; a line with only a value sets the binding `_`
(what a bare `--pipe` declares). Each frame reads what has arrived, up to 4 KiB, and applies every complete line
in it; a faster writer is read over the following frames. A value must parse whole (`1,0,0,1` for a `vec4`, not
`1,0`), or the line is reported on standard error and ignored.

Bindings work in most `#define`s, for example the palette in `bars.glsl`:

```glsl
#define PALETTE @fg:#3366b2, @fg2:(@fg:#a0a0b2)
```

Without `--pipe=fg`, the first color is `#3366b2`; with it, `#3366b2` until the first `fg` value arrives, then that
value. A default is a single symbol after the colon; brackets take an expression, and bindings nest: the second color
is `fg2` once it is piped, until then the `fg` value, and `#a0a0b2` before either. Another example:

```glsl
#define BACKGROUND @bg:(@fg:#3C3CA8 * 0.4)
```

Sending values:

```bash
# type them
$ glava --pipe=fg
fg = #FF0000
# or pipe them
$ echo "fg = #FF0000" | glava --pipe=fg
# a color per song playing in MPD
$ while true; do echo fg = \#$(mpc | head -n 1 | md5sum | cut -c 1-6); sleep 0.35; done | glava --pipe=fg
```

The same pipe takes commands: `#request NAME ARGS` applies a request to the running GLava, as in `rc.glsl`.
`setgeometry` and `setmonitor` move and resize the window; `setbg`, `setidle`, `setidlehide`, `setchannel`, `setframerate`, `settitle`, `timecycle`,
`setgravitystep`, `setfftscale`, `setfftcutoff`, `setautogain`,
`setautogainattack`, `setautogainrelease`, `setprintframes`,
`setfullscreencheck`, `setforcegeometry` and `setforceraised` change at once too. A reload keeps them, as if given with
`-r`. The other requests set up the window, audio or shaders: one sent this way is checked against the limits `rc.glsl`
has, and kept, and the next reload applies it (`#request mod radial`, then `#reload`, switches the module in the same
window). `uniform`, `transform` and `nativeonly` only work inside a module, so the pipe refuses them. A bad command
is reported on standard error and ignored.

```bash
$ { echo '#request setgeometry 0 0 1920 300'; sleep 5; echo '#request setbg 202020ff'; cat; } | glava --pipe=fg
```

`#define NAME VALUE` sets a `#define` from the next reload on, like `-D NAME=VALUE` (it replaces a `-D` of the same
name); `#undef NAME` drops it again, back to the `-D` value or the module's own. `#reload` reloads like `SIGUSR1`. A reload re-reads `rc.glsl` and the module in the same window and OpenGL
context, so it takes a few frames, unless a setting that makes the window changed (`setopacity`, `setxwintype`,
`addxwinstate`, `setversion`, `setswap`, `setclickthrough`, the window hints): then GLava makes a new
window. The audio input keeps running unless its own settings changed, and so do piped values, the
`--pipe=background` color included. If a shader then fails to compile (a `#define` value that is not GLSL, say), or
the configuration has an error (a bad color, an `@name` with no default, a request its handler refuses), the reload
is undone: the window keeps the running shaders where it was, and the `#request`, `#define` and `#undef` commands sent
since the last reload are dropped, so the next reload does not meet them; the requests that applied at once stay. With
`--status-fd` it sends a `reload_failed` event after the errors. A hard reload (a new window) cannot be
undone, and one that fails ends GLava as a start would. A line can be up to 4095 characters long.

`glava --watch` reloads by itself when a configuration or shader file it loaded changes: the entry file, the module, its
settings and what they include, and a copy of one made later in `~/.config/glava`. Save a file with an error in it and
the running shaders stay, until the next save.

A program that drives GLava can tell its reloads apart: `#reload ID` gives the ID (up to 64 letters, digits and
`._:-`) back in the event, `{"event":"reload","id":"42"}` or `{"event":"reload_failed","id":"42"}`. Several reloads
asked for at once become one, whose event has the last ID.

```bash
$ { sleep 5; echo '#define INVERT 1'; echo '#define BAR_OUTLINE_WIDTH 2'; echo '#reload'; cat; } | glava -m bars --pipe=fg
```

## Writing your own module

GLava sets up OpenGL and the window for a chain of 2D fragment shaders, run per pixel, and processes `#request`
directives in the shader sources to feed them uniforms (audio, the window size, time). All of the drawing happens in
the shaders, compiled when GLava starts, so a module can display the audio however it likes. `glava --check -m NAME`
compiles a module without opening a window and prints every error.

1. Create a directory for the module in your configuration directory (`~/.config/glava/mymodule`).
2. Write `1.frag` in it: the first shader, and the output when it is the only one. Further passes are `2.frag`,
   `3.frag`, ...; a pass reads the previous one's output with `#request uniform "prev" NAME` and a `sampler2D NAME`.
3. Optionally, write a settings file next to the module directory (`mymodule.glsl`) and include it, the installed copy
   first and the user's second so it can override:

   ```glsl
   #include "@mymodule.glsl"
   #include ":mymodule.glsl"
   ```

   `@` is the installed shaders' directory, `:` the configuration directory (which falls back to the installed one).

Processed audio comes as a `sampler1D` per channel:

```glsl
/* The texture size, for smoothing */
#request uniform "audio_sz" audio_sz
uniform int audio_sz;

#request uniform "audio_l" audio_l
#request transform audio_l "fft"
uniform sampler1D audio_l;

#request uniform "audio_r" audio_r
#request transform audio_r "fft"
uniform sampler1D audio_r;

#include ":util/smooth.glsl"
```

and `smooth_audio` reads it, smoothed with the settings in `smooth_parameters.glsl`. The music's level comes as four
floats, computed once a frame from the newest samples:

```glsl
#request uniform "bass" bass /* 20-250 Hz */
uniform float bass;
#request uniform "mid" mid   /* 250-2000 Hz */
uniform float mid;
#request uniform "high" high /* 2000-16000 Hz */
uniform float high;
#request uniform "beat" beat /* 1 on a beat (a rise in the bass), fading to 0 in about a tenth of a second */
uniform float beat;
#request uniform "vu_l" vu_l     /* the left channel's level, dBFS (a full-scale sine is 0), as a VU meter shows it */
uniform float vu_l;
#request uniform "peak_l" peak_l /* its peak, dBFS, held 1.5 s and then falling 20 dB a second; vu_r, peak_r: right */
uniform float peak_l;
#request uniform "wave_l" wave_l /* the left channel's newest 1024 samples, 0 to 1 around 0.5, starting on a rise */
uniform sampler1D wave_l;        /* through zero so a steady tone stands still; wave_r: right */
#request uniform "cursor" cursor /* the pointer, in gl_FragCoord's pixels; (-1, -1) while it is outside the window */
uniform vec2 cursor;
```

`audio_l` and `audio_r` hold one transform a frame, shared by every stage; `wave_l` and `wave_r` are always the
waveform, so a module can draw both.

Each band runs from 0 to 1 against its own peak of the last few seconds, so a quiet track moves as much as a loud one,
and silence is 0. `smooth_audio`:

```glsl
float v = smooth_audio(audio_l, audio_sz, index); /* index from 0.0 (inclusive) to 1.0 (exclusive) */
```

A pass writes its output to `fragment`, from `main`:

```glsl
out vec4 fragment;
void main() {
    fragment = #ff0000;
}
```

### The frame before

`prev` is the pass before this one in the same frame. `last` is what the pass itself drew in the frame before, for trails,
feedback and histories (`waterfall` is made with it):

```glsl
#request uniform "last" last
uniform sampler2D last;

void main() {
    vec4 trail = texelFetch(last, ivec2(gl_FragCoord.xy), 0) * 0.95;
    ...
}
```

It is the window's size with 8 bits a channel, and empty (all 0) at the start and after a resize or reload. The module's
last pass draws to the window, which keeps nothing, so a pass that reads `last` needs another after it, if only to copy it.
The gallery's `trails` preset is a small module that does this, and `cursor-light` one that reads `cursor`.

### Image textures

A pass can also keep data between frames with more precision, or hand more than its output to the next pass, in image textures (image
load/store, OpenGL 4.2: set `#request setversion 4 2` and `#request setshaderversion 420` or later in `rc.glsl`).
GLava makes each one the window's size, shared by every pass of the module, zeroed when it is made and when the
window is resized; the shaders clear it themselves otherwise. Declare one with its unit, as modules written for
upstream's patched builds (NCS_Spectrum_GLava) do:

```glsl
layout(binding = 5, r32ui) uniform uimage2D depth; /* unit 5, the same image in every pass that declares it */
```

or ask GLava for one by name, and let it pick the unit:

```glsl
#request image acc r32f
layout(r32f) uniform image2D acc;
```

Formats: `rgba32f rgba16f rg32f rg16f r32f r16f rgba8 r8 rgba32ui rg32ui r32ui rgba8ui rgba32i rg32i r32i rgba8i`.
GLava puts a memory barrier between passes, so a pass reads what the previous one stored.
