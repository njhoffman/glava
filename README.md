

**GLava** is a general-purpose, highly configurable OpenGL audio spectrum visualizer for X11. For a demonstration, [see this demo](https://streamable.com/dgpj8). 
This is a maintained fork of [jarcode-foss/glava](https://github.com/jarcode-foss/glava) (no commits since 2021): it builds with current compilers, fixes upstream bugs, and adds options for driving GLava from other programs (see `CHANGELOG.md`). Report issues [here](https://github.com/njhoffman/glava/issues); the upstream issues and wiki are still linked below for reference.

**Compiling:**

```bash
$ git clone https://github.com/njhoffman/glava
$ cd glava
$ meson setup build --prefix /usr
$ ninja -C build
$ sudo ninja -C build install
```

Each release on GitHub also has a source tarball, `glava-X.Y.Z.tar.gz` with its `.sha256`, that builds without git.

To uninstall, run `sudo ninja -C build uninstall` from the same build directory: Meson removes every file the install wrote (it reads `build/meson-logs/install-log.txt`, so keep that directory).

You can pass `-Dbuildtype=debug` to Meson for debug builds of glava, and `-Dstandalone=true` to run glava directly from the `build` directory.

GLava builds with Meson. The `Makefile` is a thin wrapper for older packaging scripts (`make [BUILD=debug] [INSTALL=standalone] && make DESTDIR=... install`): it builds in its own `build-make/` directory. Package maintainers are encouraged to use Meson directly.

**Requirements:**

- Linux or BSD, X11 (libX11, Xext, Xrandr, Xrender), OpenGL 3.3, PulseAudio or PipeWire's pulse server
- Meson, Ninja, pkg-config and a C compiler; Clang also needs libBlocksRuntime
- Optional: GLFW 3.1+ (`-Dglfw=true`)

Packages for the default build (the lists CI installs, `tools/ci.sh deps`):

```bash
# Debian, Ubuntu
sudo apt-get install build-essential meson ninja-build pkg-config \
    libpulse-dev libx11-dev libxext-dev libxrandr-dev libxrender-dev libgl-dev
# Arch
sudo pacman -S --needed base-devel meson ninja pkgconf libpulse libx11 libxext libxrandr libxrender mesa
```

Optional packages (Debian names): `clang libblocksruntime-dev` for Clang, `libglfw3-dev` for GLFW. Tests (`just test`) also
use `bats bash-completion zsh fish groff man-db xvfb xauth libgl1-mesa-dri mesa-utils x11-apps x11-utils imagemagick
python3-pil pulseaudio pulseaudio-utils desktop-file-utils feh curl xdotool fzf python3-gi python3-gi-cairo gir1.2-gtk-3.0` (fish is optional: its completion tests skip without it).

## Installation
This fork has an Arch Linux package, which provides and replaces `glava`. Each [release](https://github.com/njhoffman/glava/releases)
from 1.58.1 on has its `PKGBUILD` attached: download it into an empty directory and run `makepkg -si` there. The copy in
`packaging/arch/glava-njhoffman` may be a few releases behind.

The distribution packages below build upstream's 1.6.3, without this fork's changes. If your distribution is not listed please use the compilation instructions above.

- Arch Linux [`glava` package](https://www.archlinux.org/packages/community/x86_64/glava/), or [`glava-git` AUR package](https://aur.archlinux.org/packages/glava-git/)
- NixOS [package](https://github.com/NixOS/nixpkgs/blob/release-18.09/pkgs/applications/misc/glava/default.nix)
- openSUSE [package](https://build.opensuse.org/package/show/X11:Utilities/glava)

## Configuration

GLava will start by looking for an entry point in the user configuration folder (`~/.config/glava/rc.glsl`), and will fall back to an `rc.glsl` in the `glava/` folder of each `$XDG_CONFIG_DIRS` entry, then the shader installation folder (`/etc/xdg/glava`), which also provides any file a configuration folder leaves out. The entry point will specify a module to load and should set global configuration variables. Configuration for specific modules can be done in their respective `.glsl` files, which the module itself will include.

You should start by running `glava --copy-config`. This will copy over default configuration files and create symlinks to modules in your user config folder. A user configuration directory may also hold only the files you change, such as a lone `rc.glsl`: what it lacks (module settings, `util/`) comes from the system configuration (see `docs/configuration.md`). Running `--copy-config` again brings the defaults of a newer version; a file you changed is kept as `FILE.bak`.

To embed GLava in your desktop (for EWMH compliant window managers), run it with the `--desktop` flag and then position it accordingly with `#request setgeometry x y width height` in your `rc.glsl`.

For more information, see [docs/configuration.md](docs/configuration.md) (configuration directories, colors, piping values, writing modules), `man glava`, and the comments in `rc.glsl`.

## Desktop window compatibility

GLava aims to be compatible with _most_ EWMH compliant window managers. Below is a list of common window managers and issues specific to them for trying to get GLava to behave as a desktop window or widget:

| WM | Works | Details
| :---: | --- | --- |
| Mutter (GNOME, Budgie) | yes | `"native"` (default) opacity should be used
| KWin (KDE) | yes | "Show Desktop" [temporarily hides GLava](https://github.com/jarcode-foss/glava/issues/4#issuecomment-419729184)
| Openbox (LXDE or standalone) | yes | No issues
| Xfwm (XFCE) | yes | No issues
| Fluxbox | yes | No issues
| IceWM | yes | No issues
| Bspwm | yes | No issues
| Herbstluftwm | yes | `hc rule windowtype~'_NET_WM_WINDOW_TYPE_DESKTOP' manage=off` can be used to unmanage desktop windows
| Unity | yes | No issues
| AwesomeWM | yes | Defaults to unmanaged
| i3 (and i3-gaps) | yes | Defaults to unmanaged
| spectrwm | yes | Defaults to unmanaged
| EXWM | no | EXWM does not have a desktop, and forces window decorations
| Enlightenment | untested | Needs testing
| qtile | untested | No `--desktop` preset ([upstream #241](https://github.com/jarcode-foss/glava/issues/241)); `#request setxwintype "!"` leaves the window unmanaged
| dwm | with a patch | Tiles desktop windows ([upstream #212](https://github.com/jarcode-foss/glava/issues/212)): use a desktop-window patch, or `#request setxwintype "!"`, which dwm does not manage
| Xmonad | yes | No issues after enabling ewmh hints via `XMonad.Hooks.EwmhDesktops.ewmh`
| Any non EWMH-compliant WM | no | Window types and hints will not work if the window manager does not support the EWMH standards.

Note that some WMs listed without issues have specific overrides when using the `--desktop` flag. See the `shaders/glava/env_*.glsl` files for details.

## Preset gallery

`presets/` holds small examples of what GLava's settings can do: each module, palettes and GLSL colors, sizes that follow
the window, smoothing, piped colors, frequency limits, a translucent window and modules of your own (a glow in two passes, trails, one that follows the pointer). `glava-gallery`
(`just gallery` from a checkout) browses them with fzf. The preview says what a preset shows and the exact settings
that make it, against the installed defaults; Enter runs it in its own window, or turns it off if it is running
(alt-enter opens it beside the others, ctrl-x closes them all). The windows leave the keyboard focus with the list,
where the window manager allows it. Presets get a configuration directory of their own, so `~/.config/glava` is never touched. They listen
to the default output while it plays, else to one that does; alt-a steps through the outputs that play and a generated
signal, for a machine that plays nothing. f1 lists every key, ctrl-\ opens a menu of actions. The list takes its colors, borders and prompt from your own fzf options. `glava-gallery --test` runs
them all (`--all`: in every color style) and names those that do not work; `glava-gallery --bench` measures what each costs (its
time a frame, CPU and memory), which the preview then shows.

`glava-gallery web --open` (`just gallery-web`) is the gallery in the browser: a short clip of each preset, in every style, to
browse, search and sort by rating or cost. An opened preset has a control for each of its settings (sliders, color
pickers, menus), and a glava window beside the browser follows them as they move. Save what you make as a preset of your
own, try it on the desktop where [backdrop](https://github.com/njhoffman/backdrop) draws its visualizers, or export it
to backdrop. The page is for this machine only. The clips are recorded out of sight (that
needs Xvfb and ffmpeg) and kept in `~/.cache/glava/gallery`, a style's when it is first looked at; `glava-gallery web
--record --all` (`just gallery-clips`) makes them all at once, which takes an hour or more the first time. A clip is made
anew only when its preset, its style, the module's shaders or GLava's renderer changed, and deleted after a week without use. `index.json`
beside the clips names each preset's clip in each style, and what `--bench` measured of it, for other programs.

Each preset also comes in some 25 color styles (`styles/*.style`: fire, ice, neon, flowing and bass-driven ones), and the
list says how many: shift-left and shift-right step through them, on a running preset in its window. alt-1 to alt-3
rate the preset in the style it has, alt-0 hides it (alt-h shows the hidden ones, alt-backspace takes a rating back),
and alt-r reports what your ratings say: the modules, styles and settings you like, and what to try next. Ratings, and
presets and styles of your own, are in `~/.config/glava/gallery`. It needs fzf 0.40 or later and python3; demo mode needs GTK 3 for
Python and the editor rofi (`glava-gallery --help` names the packages).

ctrl-d (or `just demo`, without the list) is demo mode: one preset after another, 20 seconds each, with its name in the
corner of the window and the list following along. The keys work in its window once that has the focus: `?` lists them
(arrows or h/l for the preset, with shift for its style; 1 to 3 rate, 0 hides; i its settings, I frame rate and resource
use; c goes through every style too, a switches to sample audio, space pauses, q leaves). Enter on a preset in the list
leaves it too. It needs GTK 3 for Python (python3-gi, python3-gi-cairo, gir1.2-gtk-3.0).

ctrl-e in the list, or e in demo mode, edits a preset in rofi menus: every setting of its module, with what it does and
takes, its colors, and the window and audio settings. Changes show at once; alt-s (s in demo mode) saves them over the
preset or under a new name, always in your own directory, and alt-u (r) drops them. alt-N starts a new preset.

A preset is a short text file: `# title:` and `# shows:` lines, then GLava's arguments, one per line:

```
# title: Bars colored by frequency
# shows: COLOR_MODE SPECTRUM: each bar takes its color from its place in the spectrum
-m bars
-D COLOR_MODE=SPECTRUM
-D PALETTE=#ff3030, #ffd030, #40e060, #30c0ff, #8050ff
```

## Driving GLava from scripts

`--pipe` lets another program change colors and the modules' numeric settings while GLava runs. `examples/` has drivers to start from:

- `pywal-colors.sh | glava --pipe=fg --pipe=bg`: pywal's (or wpgtk's) colors, again each time they change
- `mpd-album-colors.sh | glava --pipe=fg`: a color per album playing in MPD
- `volume-amplify.sh | glava -m bars --pipe=amplify:float`: the same bar height at any volume
- `presets.sh NAME`: switch every running GLava to another configuration directory and reload it

A program that starts GLava can follow it with `--status-fd=N`: JSON lines on a descriptor it opened, saying when the window is up (its id and geometry), each shader or configuration error with its file and line, the audio source's state, and the exit status (see `man glava`).

Several drivers can share one GLava: `{ examples/pywal-colors.sh & examples/volume-amplify.sh & wait; } | glava --pipe=fg --pipe=bg --pipe=amplify:float`.

The pipe also takes commands (`#request`, `#define`, `#undef`, `#reload`), described in [docs/configuration.md](docs/configuration.md) and `glava(1)`.

## Starting GLava with the session

An install (not a standalone build) includes a systemd user unit that runs `glava -d`, restarting it when it fails but not on a configuration error:

```bash
systemctl --user enable --now glava.service
systemctl --user edit glava.service    # other arguments: ExecStart= then ExecStart=/path/to/glava -d -m radial
```

Under a plain X session (no systemd graphical session), run `systemctl --user import-environment DISPLAY XAUTHORITY` first, e.g. in `~/.xinitrc`. For an XDG desktop's autostart instead, copy `share/glava/glava.desktop` from the install prefix to `~/.config/autostart/`.

## Reading from MPD's FIFO output

Add the following to your `~/.config/mpd.conf`:

```
audio_output {
    type                    "fifo"
    name                    "glava_fifo"
    path                    "/tmp/mpd.fifo"
    format                  "22050:16:2"
}
```

Note the `22050` sample rate -- this is the reccommended setting for GLava. Restart MPD (if nessecary) and start GLava with `glava --audio=fifo`. For another format, tell GLava what it reads: `"44100:f:2"` needs `setsamplerate 44100` and `setfifoformat float`, and `"44100:24:2"` `setfifoformat s24_32`, in `rc.glsl` or with `-r`.

## Using GLava with OBS

Add a "Window Capture (Xcomposite)" source in OBS and pick the GLava window. The plugin GLava used to ship was removed in
1.53.0: it needed the GLX renderer that OBS dropped in version 28.

## Performance

GLava will have a notable performance impact by default due to relatively high update rates and smoothing (`setinterpolate`, off by default, adds to it). FFT computations are performed on the CPU, so you may wish to _lower_ `setsamplesize` and `setbufsize` on old hardware.

However, there is functionality to prevent GLava from unessecarily eating resources. GLava will always halt completely when obscured, so a fullscreen application covering the visualizer should enounter no issues (ie. games). If you wish for GLava to halt rendering when _any_ fullscreen application is in focus regardless of visibility, you can set `setfullscreencheck` to `true` in `rc.glsl`.

GLava pauses rendering once the input has been silent for `setidle` seconds (3 by default), so a silent visualizer costs almost nothing; `setidlehide` also clears it.

**NVIDIA on hybrid-graphics laptops:** if each GLava window makes Xorg use hundreds of megabytes of GPU memory, turn off the driver's application-controlled antialiasing ([upstream #165](https://github.com/jarcode-foss/glava/issues/165)), and add the command to your autostart:

```bash
nvidia-settings -a "FSAAAppControlled=0"
```

Any serious performance and/or updating issues (low FPS/UPS) should be reported. At a minimum, modules should be expected to run smoothly on Intel HD graphics and software rasterizers like `llvmpipe`.

## Licensing

GLava is licensed under the terms of the GPLv3, with the exemption of `khrplatform.h`, which is licensed under the terms in its header. GLava includes some (heavily modified) source code that originated from [cava](https://github.com/karlstav/cava), which was initially provided under the MIT license. The source files that originated from cava are the following:

- `[cava]/input/fifo.c -> [glava]/fifo.c`
- `[cava]/input/fifo.h -> [glava]/fifo.h`
- `[cava]/input/pulse.c -> [glava]/pulse_input.c`
- `[cava]/input/pulse.h -> [glava]/pulse_input.h`

The below copyright notice applies for the original versions of these files:

`Copyright (c) 2015 Karl Stavestrand <karl@stavestrand.no>`

**The noted files above are all sublicensed under the terms of the GPLv3**. The MIT license is included for your convenience and to satisfy the requirements of the original license, although it no longer applies to any code in this repository. You will find the original copyright notice and MIT license in the `LICENSE_ORIGINAL` file for cava.

The below copyright applies for the modifications to the files listed above, and the remaining sources in the repository:

`Copyright (c) 2017 Levi Webb`
