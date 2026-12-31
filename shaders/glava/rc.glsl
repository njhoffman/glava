
/* The module to use. A module is a set of shaders used to produce
   the visualizer. The structure for a module is the following:
   
   module_name [directory]
       1.frag [file: fragment shader],
       2.frag [file: fragment shader],
       ...
       
   Shaders are loaded in numerical order, starting at '1.frag',
   continuing indefinitely. The results of each shader (except
   for the final pass) is given to the next shader in the list
   as a 2D sampler.
   
   See documentation for more details. */
#request mod bars

/* Window hints. `setfocused false` opens the window without taking
   the keyboard focus, where the window manager allows it */
#request setfloating  false
#request setdecorated true
#request setfocused   false
#request setmaximized false

/* Set window background opacity mode. Possible values are:
   
   "native" - True transparency provided by the compositor. Can
              reduce performance on some systems, depending on
              the compositor used.
   
   "xroot"  - Maintain a copy of the root window's pixmap
              (usually the desktop background) to provide a
              pseudo-transparent effect. Useful when no compositor
              is available or native transparency isn't nessecary.
              Has very little performance impact.
    
   "none"   - Disable window opacity completely.

   With no compositor running, "native" would draw a black window: GLava uses "xroot" instead when there is a
   wallpaper to copy, and says so. */
#request setopacity "native"

/* Whether to average and mirror left and right audio input channels.
   This may cause some modules to only render a single channel. */
#request setmirror false

/* Which captured channel to show: "both", or "left" or "right"
   on both sides (one speaker), or "mono" for their average.
   Unlike setmirror, modules keep their two-channel layout. */
#request setchannel "both"

/* OpenGL context and GLSL shader versions, do not change unless
   you *absolutely* know what you are doing. */
#request setversion 3 3
#request setshaderversion 330

/* Window title */
#request settitle "GLava"

/* Window geometry (x, y, width, height), each in pixels or as a
   percentage of the monitor (`0 75% 100% 25%`: along the bottom
   quarter). Relative to the monitor `setmonitor` names, otherwise to
   the whole screen. The window manager picks the place while this is
   `0 0 800 600`; change it and the window goes where it says. */
#request setgeometry 0 0 800 600

/* The monitor `setgeometry` is relative to: an output name (`glava
   --list=monitors`), "primary", an index from 0 (left to right), or
   "none" for the whole screen. GLava follows the monitor when the
   layout changes. */
#request setmonitor "none"

/* The window height that module sizes (`PX(...)` in the module
   settings: bar width, radius, amplify, ...) are written for. The
   sizes scale with the window's own height, so one configuration
   looks the same on monitors of different heights. 0 keeps them in
   pixels. */
#request setreference 0

/* Window background color (RGBA format).
   Does not work with `setopacity "xroot"` */
#request setbg 00000000

/* (X11 only) EWMH Window type. Possible values are:
   
   "desktop", "dock",   "toolbar", "menu",
   "utility", "splash", "dialog",  "normal"
   
   This will set _NET_WM_WINDOW_TYPE to _NET_WM_WINDOW_TYPE_(TYPE),
   where (TYPE) is the one of the window types listed (after being
   converted to uppercase).
   
   Alternatively, you can set this value to "!", which will cause
   the window to be unmanaged. If this is set, then `addxwinstate`
   will do nothing, but you can use "!+" and "!-" to stack on top
   or below other windows.
*/
#request setxwintype "normal"

/* (X11 only) EWMH Window state atoms (multiple can be specified).
   Possible values are:
   
   "modal", "sticky", "maximized_vert", "maximized_horz",
   "shaded", "skip_taskbar", "skip_pager", "hidden", "fullscreen",
   "above", "below", "demands_attention", "focused", "pinned"
   
   This will add _NET_WM_STATE_(TYPE) atoms to _NET_WM_STATE,
   where (TYPE) is one of the window states listed (after being
   converted to uppercase).
   
   The lines below (commented out by default) are of relevance
   if you are trying to get GLava to behave as a desktop widget
   and your WM is not correctly responding to the "desktop" value
   for `setxwintype`.
*/
// #request addxwinstate "sticky"
// #request addxwinstate "skip_taskbar"
// #request addxwinstate "skip_pager"
// #request addxwinstate "above"
// #request addxwinstate "pinned"

/* (X11 only) Use the XShape extension to support clicking through
   the GLava window. Useful when you want to interact with other
   desktop windows (icons, menus, desktop shells). Enabled by
   default when GLava itself is a desktop window. */
#request setclickthrough false

/* Audio source

   When the "pulseaudio" backend is set, this is the name (or index)
   of a PulseAudio source to record from, such as an output's monitor
   ("alsa_output.pci-0000_00_1b.0.analog-stereo.monitor"; `pactl list
   sources short` lists them). A named source stays put; "auto" records
   the default output's monitor and follows it when it changes.
   
   When the "fifo" backend is set, "auto" is interpreted as
   "/tmp/mpd.fifo". Otherwise, a valid path should be provided. */
#request setsource "auto"

/* Buffer swap interval (vsync), set to '0' to prevent
   waiting for refresh, '1' (or more) to wait for the specified
   amount of frames. */
#request setswap 1

/* Linear interpolation for audio data frames. Drastically
   improves smoothness with configurations that yield low UPS
   (`setsamplerate` and `setsamplesize`), or monitors that have
   high refresh rates.
   
   This feature itself, however, will effect performance as it
   will have to interpolate data every frame on the CPU. It will
   automatically (and temporarily) disable itself if the update
   rate is close to, or higher than the framerate:
   
   if (update_rate / frame_rate > 0.9) disable_interpolation;
   
   This will delay data output by one update frame, so it can
   desync audio with visual effects on low UPS configs. */
#request setinterpolate false

/* Frame limiter, set to the frames per second (FPS) desired or
   simply set to zero (or lower) to disable the frame limiter. */
#request setframerate 0

/* Pause rendering once the input has been silent for this many
   seconds, which leaves time for the visuals to settle. While
   paused GLava only redraws when the window changes, and sound
   resumes rendering within 50ms. Set to 0 to always render. */
#request setidle 3

/* While paused by `setidle`, show only the background color
   (`setbg`; transparent with "native" opacity) instead of the
   last frame, so a desktop visualizer disappears when nothing
   plays. With "xroot" opacity the window shows the plain
   background color, not the wallpaper. */
#request setidlehide false

/* Scale the captured audio so its peak follows this level (0 to
   1), for every module: a quiet track is raised and a loud one
   lowered. The gain falls within `setautogainattack` seconds when
   the input gets louder and rises within `setautogainrelease`
   seconds when it gets quieter, and holds through silence. 0 is
   off; 0.5 to 0.7 suits the installed modules. */
#request setautogain 0
#request setautogainattack 0.1
#request setautogainrelease 4

/* Suspends rendering if a fullscreen window is focused while
   GLava is still visible (ie. on another monitor). This prevents
   rendering from interfering with other graphically intensive
   tasks. `covered` only suspends it while that window covers
   all of GLava's, so a visualizer on another monitor keeps
   moving.

   If GLava is minimized or completely obscured, it will not
   render regardless of this option. */
#request setfullscreencheck false

/* Enable/disable printing framerate every second. 'FPS' stands
   for 'Frames Per Second', and 'UPS' stands for 'Updates Per
   Second'. Updates are performed when new data is submitted
   by pulseaudio, and require transformations to be re-applied
   (thus being a good measure of how much work your CPU has to
   perform over time). Off by default: a line every second fills
   the journal of a glava started by systemd or autostart. */
#request setprintframes false

/* PulseAudio sample buffer size. Lower values result in more
   frequent audio updates (also depends on sampling rate), but
   will also require all transformations to be applied much 
   more frequently (CPU intensive).
   
   High (>2048, with 22050 Hz) values will decrease accuracy
   (as some signals can be missed by transformations like FFT)
   
   The following settings (@22050 Hz) produce the listed rates: 
   
   Sample    UPS                  Description
   - 2048 -> 43.0  (low accuracy, cheap), use with < 60 FPS
   - 1024 -> 86.1  (high accuracy, expensive), use with >= 60 FPS
   -  512 -> 172.3 (extreme accuracy, very expensive), use only
                   for graphing accurate spectrum data with
                   custom modules.
   
   If the framerate drops below the update rate, the update rate
   will be locked to the framerate (to prevent wasting CPU time).
   This behaviour means you can use a 1024 sample size on a 60Hz
   monitor with vsync enabled to get 60FPS and 60UPS.
   
   For high refresh rate monitors (120+ Hz), it's recommended to
   also stick with the 1024 sample size and use interpolation to
   smooth the data, as accuracy beyond this setting is mostly
   meaningless for visual purposes.
*/
#request setsamplesize 1024

/* PulseAudio capture fragment, in milliseconds. 0 asks for one
   read (`setsamplesize`) at a time, a few milliseconds, which
   makes PipeWire shrink its period for every stream on the
   graph; 20 to 30 avoids that at the cost of bursty updates. */
#request setlatency 0

/* Audio buffer size to be used for processing and shaders. 
   Increasing this value can have the effect of adding 'gravity'
   to FFT output, as the audio signal will remain in the buffer
   longer.

   This value has a _massive_ effect on FFT performance and
   quality for some modules. */
#request setbufsize 4096

/* PulseAudio sample rate. Lower values can add 'gravity' to
   FFT output, but can also reduce accuracy. Most hardware
   samples at 44100Hz.
   
   Lower sample rates also can make output more choppy, when
   not using interpolation. It's generally OK to leave this
   value unless you have a strange PulseAudio configuration.

   With the "fifo" audio backend, set this to the rate the writer
   sends (MPD's fifo output format): the FIFO carries no rate, and it
   sets how long a pause in the input is taken for silence.

   On PulseAudio (not PipeWire), a rate the device's is not a multiple
   of would move the device to another rate: GLava captures at the
   closest rate that divides the device's instead, and says so. */
#request setsamplerate 22050

/* What the "fifo" audio backend reads: s16, s24 (three bytes), s24_32
   (24 bits in four bytes, MPD's format 24), s32 or float samples, and
   how many channels, 1 to 8. The first two are left and right. MPD's
   format "44100:f:2" is `setsamplerate 44100`, float and 2 here. */
#request setfifoformat s16
#request setfifochannels 2

/* Do the gravity and averaging of the spectrum on the GPU instead of
   the CPU (the Fourier transform itself runs on the CPU either way).
   Avoid it on old integrated graphics hardware. */
#request setaccelfft true

/*                    ** DEPRECATED **
   Force window geometry (locking the window in place), useful
   for some pesky WMs that try to reposition the window when
   embedding in the desktop.
   
   This routinely sends X11 events and should be avoided. */
#request setforcegeometry false

/*                    ** DEPRECATED **
   Force window to be raised (focused in some WMs), useful for
   WMs that have their own stacking order for desktop windows.
   
   This routinely sends X11 events and should be avoided. */
#request setforceraised false

/*                    ** DEPRECATED **
   Scale down the audio buffer before any operations are 
   performed on the data. Higher values are faster.
   
   This value can affect the output of various transformations,
   since it applies (crude) averaging to the data when shrinking
   the buffer. It is reccommended to use `setsamplerate` and
   `setsamplesize` to improve performance or accuracy instead. */
#request setbufscale 1
