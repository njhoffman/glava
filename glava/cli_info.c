#include <stdlib.h>
#include <stdio.h>
#include <stdbool.h>
#include <string.h>
#include <dirent.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/ioctl.h>

#include "cli_info.h"
#include "fifo.h"
#include "render.h"
#include "completions.h"
#include "xwin.h"

/* Requests accepted by `#request` and `--request`. Keep in sync with the
   `handlers[]` table in render.c (tests/cli.bats checks the names match).
   `args` names the arguments; `choices` lists fixed values for the first
   argument (space separated), used by the completion scripts. */
struct cli_request {
    const char* name;
    const char* args;
    const char* choices;
    const char* desc;
};

#define BOOL_CHOICES "true false"

static const struct cli_request cli_requests[] = {
    { "mod",                "MODULE",           NULL,           "module (shader set) to load" },
    { "setopacity",         "MODE",             "native xroot none",
      "window opacity: compositor transparency, root pixmap copy, or none" },
    { "setmirror",          "BOOL",             BOOL_CHOICES,   "average and mirror the left and right channels" },
    { "setchannel",         "CHANNEL",          "both left right mono",
      "the captured channel both sides show (mono: their average)" },
    { "setfullscreencheck", "WHEN",             "true false covered", "pause rendering while a fullscreen window is focused" },
    { "setbg",              "RRGGBBAA",         NULL,           "window background color (hex)" },
    { "setbgf",             "R G B A",          NULL,           "window background color (floats 0-1)" },
    { "settesteval",        "RRGGBBAA",         NULL,           "expected pixel color in test mode" },
    { "nativeonly",         "BOOL",             BOOL_CHOICES,   "skip this shader stage unless opacity is native (deprecated)" },
    { "setfloating",        "BOOL",             BOOL_CHOICES,   "window hint: floating" },
    { "setdecorated",       "BOOL",             BOOL_CHOICES,   "window hint: decorations" },
    { "setfocused",         "BOOL",             BOOL_CHOICES,   "window hint: focused on start" },
    { "setmaximized",       "BOOL",             BOOL_CHOICES,   "window hint: maximized" },
    { "setversion",         "MAJOR MINOR",      NULL,           "OpenGL context version" },
    { "setshaderversion",   "VERSION",          NULL,           "GLSL version for shaders (e.g. 330)" },
    { "setgeometry",        "X Y WIDTH HEIGHT", NULL,           "window position and size: pixels or N% of the monitor" },
    { "setmonitor",         "MONITOR",          "primary none", "monitor for setgeometry: an output, primary or an index" },
    { "setxwintype",        "TYPE",             "desktop dock toolbar menu utility splash dialog normal !",
      "EWMH window type (X11); ! leaves the window unmanaged" },
    { "addxwinstate",       "STATE",            "modal sticky maximized_vert maximized_horz shaded skip_taskbar "
                                                "skip_pager hidden fullscreen above below demands_attention "
                                                "focused pinned",
      "add an EWMH window state (X11), repeatable" },
    { "setsource",          "SOURCE",           "auto",         "audio source: PulseAudio source or FIFO path" },
    { "setclickthrough",    "BOOL",             BOOL_CHOICES,   "let clicks pass through the window (X11 XShape)" },
    { "setforcegeometry",   "BOOL",             BOOL_CHOICES,   "keep re-applying the geometry (deprecated)" },
    { "setforceraised",     "BOOL",             BOOL_CHOICES,   "keep raising the window (deprecated)" },
    { "setswap",            "INTERVAL",         "0 1",          "buffer swap interval: 0 disables vsync" },
    { "setframerate",       "FPS",              "0",            "frame limiter; 0 or lower disables it" },
    { "setreference",       "HEIGHT",           "0 1080 1440",  "window height module sizes are written for; 0 is pixels" },
    { "setidlehide",        "BOOL",             BOOL_CHOICES,   "while idle, show only the background color" },
    { "setidle",            "SECONDS",          "3",            "pause rendering after this long of silent input; 0 never pauses" },
    { "setautogain",        "LEVEL",            "0 0.5",        "scale the input so its peak follows LEVEL (0 to 1); 0 is off" },
    { "setautogainattack",  "SECONDS",          "0.1",          "setautogain: how fast the gain falls when the input gets louder" },
    { "setautogainrelease", "SECONDS",          "4",            "setautogain: how fast the gain rises when the input gets quieter" },
    { "setprintframes",     "BOOL",             BOOL_CHOICES,   "print FPS and UPS every second" },
    { "settitle",           "TITLE",            NULL,           "window title" },
    { "setbufsize",         "SAMPLES",          NULL,           "audio buffer size used for processing" },
    { "setbufscale",        "SCALE",            NULL,           "scale down the audio buffer first (deprecated)" },
    { "setsamplerate",      "HZ",               "22050 44100 48000", "PulseAudio sample rate" },
    { "setfifoformat",      "FORMAT",           "s16 s24 s24_32 s32 float", "sample format of the FIFO input" },
    { "setfifochannels",    "COUNT",            "1 2",          "channels in the FIFO input; the first two are left and right" },
    { "setlatency",         "MS",               "0 20 30",      "PulseAudio capture fragment; 0 is one read (PipeWire: try 20-30)" },
    { "setsamplesize",      "SAMPLES",          "512 1024 2048",
      "bytes per audio read, which sets the update rate (1024: 256 frames)" },
    { "setaccelfft",        "BOOL",             BOOL_CHOICES,   "run the gravity and averaging after the FFT on the GPU" },
    { "setavgframes",       "FRAMES",           NULL,           "frames to average over" },
    { "setavgwindow",       "BOOL",             BOOL_CHOICES,   "apply a window function when averaging" },
    { "setgravitystep",     "STEP",             NULL,           "gravity falloff per second" },
    { "setsmoothpass",      "BOOL",             BOOL_CHOICES,   "enable the smoothing pass" },
    { "setsmoothfactor",    "FACTOR",           NULL,           "smoothing factor" },
    { "setsmooth",          "FACTOR",           NULL,           "smoothing amount" },
    { "setsmoothratio",     "RATIO",            NULL,           "smoothing ratio" },
    { "setinterpolate",     "BOOL",             BOOL_CHOICES,   "interpolate audio frames (smoother at low UPS)" },
    { "setfftscale",        "SCALE",            NULL,           "FFT output scale" },
    { "setfftcutoff",       "CUTOFF",           NULL,           "FFT frequency cutoff" },
    { "timecycle",          "SECONDS",          NULL,           "period of the time uniform" },
    { "transform",          "UNIFORM NAME",     NULL,           "apply a transform to an audio uniform (shaders)" },
    { "image",              "NAME FORMAT",      NULL,           "a window-sized image texture for image load/store (shaders, GL 4.2)" },
    { "uniform",            "SOURCE NAME",      NULL,           "bind a built-in value to a uniform (shaders)" },
};

#define ARRAY_LEN(a) (sizeof(a) / sizeof((a)[0]))

const char* const cli_list_kinds[] = {
    "modules", "requests", "backends", "audio", "types", "entries", "options", "defines", "monitors", "topics",
    "values", NULL
};


/* Switches, in help order: the help's Switches section, the man page's OPTIONS and the completion scripts' switch
   descriptions follow this table (tests/help.bats checks them). `arg` is the metavariable; `opt_arg` marks an
   optional argument, which getopt only accepts attached (`--pipe=fg`). `values` is what the help adds dim in
   parentheses: the allowed values and the default; NULL for none, "" when this build decides them. */
struct cli_option {
    char        short_name;
    const char* long_name;
    const char* arg;
    bool        opt_arg;
    const char* desc;
    const char* values;
};

static const struct cli_option cli_options[] = {
    { 'h',  "help",         NULL,          false, "Show this help and exit", NULL },
    { 'V',  "version",      NULL,          false, "Show the version and build type and exit", NULL },
    { 'v',  "verbose",      NULL,          false, "Print backend, shader and audio details", NULL },
    { 'd',  "desktop",      NULL,          false, "Run as a desktop window for the detected window manager", NULL },
    { 'r',  "request",      "REQUEST",     false, "Evaluate REQUEST after rc.glsl; repeatable (glava help REQUEST)",
      NULL },
    { 'm',  "force-mod",    "MODULE",      false, "Load MODULE instead of the one rc.glsl requests", "" },
    { 'e',  "entry",        "FILE",        false, "Entry file to load instead of rc.glsl", "default: rc.glsl" },
    { 'b',  "backend",      "BACKEND",     false, "Window backend", "" },
    { 'a',  "audio",        "AUDIO",       false, "Audio input backend", "" },
    { 's',  "source",       "SOURCE",      false, "Audio source: a PulseAudio source, or the FIFO's path with -a fifo",
      "default: auto" },
    { 'D',  "define",       "NAME=VALUE",  false, "Override the module's #define NAME; repeatable (glava help NAME)",
      NULL },
    { 'p',  "pipe",         "BIND[:TYPE]", true,  "Read @BIND from stdin as lines of BIND = value; repeatable",
      "TYPE: int, float, bool, vec2, vec3, vec4; default: vec4" },
    { 'i',  "stdin",        "TYPE",        true,  "Deprecated, use --pipe", NULL },
    { 'C',  "copy-config",  NULL,          false, "Copy the installed config to the user directory to edit it", NULL },
    { '\0', "color",        "WHEN",        false, "Color the help", "auto, always, never; default: auto" },
    { '\0', "list",         "KIND",        false, "List the names of KIND, one per line, for scripts and completion",
      "" },
    { '\0', "completion",   "SHELL",       false, "Print the completion script for SHELL, as glava completion does",
      "zsh, bash, fish" },
    { '\0', "check",        NULL,          false, "Compile the shaders offscreen and exit; exit 2 on errors", NULL },
    { '\0', "strict",       NULL,          false, "With --check, fail on an unused --define or unknown word", NULL },
    { '\0', "watch",        NULL,          false, "Reload when a configuration or shader file it loaded changes", NULL },
    { '\0', "print-window", NULL,          false, "Print the X window id once the window is mapped", NULL },
    { '\0', "config-dir",   "DIR",         false, "User configuration directory", "" },
    { '\0', "status-fd",    "FD",          false, "Write events as JSON lines to descriptor FD", NULL },
    { '\0', "monitor",      "MONITOR",     false, "Put the window on this monitor: an output, primary or an index",
      "default: none" },
};

/* glava's commands, words before or after the switches: `glava help [TOPIC]`, `glava completion SHELL` */
struct cli_row {
    const char* left;
    const char* desc;
};

struct cli_example {
    const char* cmd;
    const char* what;
};

struct cli_command {
    const char*              name;
    const char*              summary;
    const char*              usage[3];
    const char*              description;
    const struct cli_row     args[4];
    const struct cli_example examples[5];
    const char*              see_also;
};

static const struct cli_command cli_commands[] = {
    {
        .name    = "help",
        .summary = "Show the help for a command, module, request or value",
        .usage   = { "glava help [TOPIC]" },
        .description =
            "TOPIC is a command, a module, a request, a value that a switch or a request takes (a backend, a --list "
            "kind, setopacity's native), a module setting (a #define that -D overrides) or an entry file. Without "
            "one, glava help is glava --help. glava --list=topics lists the topics with their summaries, but for "
            "the module settings and entry files, which depend on the shaders installed.",
        .args = {
            { "TOPIC", "A command, module, request, value, module setting or entry file" },
        },
        .examples = {
            { "glava help bars",       "The bars module: what it draws and how to set it up" },
            { "glava help setopacity", "The setopacity request and the values it takes" },
            { "glava help BLOOM",      "The BLOOM setting, in every module that has it" },
            { "glava --list=topics",   "Every topic with its summary" },
        },
        .see_also = "glava --help, glava(1)",
    },
    {
        .name    = "completion",
        .summary = "Print the zsh, bash or fish completion script",
        .usage   = { "glava completion zsh | bash | fish" },
        .description =
            "The same script glava installs for the shell, and the same as --completion=SHELL. The scripts read the "
            "modules, requests and values from glava --list when Tab is pressed, so they follow the installed and "
            "user shaders.",
        .args = {
            { "zsh",  "The zsh script, _glava (site-functions)" },
            { "bash", "The bash script, glava (bash-completion's completions)" },
            { "fish", "The fish script, glava.fish (vendor_completions.d)" },
        },
        .examples = {
            { "glava completion zsh > ~/.local/share/zsh/site-functions/_glava",
              "Install the zsh completion for your user" },
            { "glava completion bash > ~/.local/share/bash-completion/completions/glava",
              "Install the bash completion for your user" },
        },
        .see_also = "glava help, glava(1)",
    },
};

/* The literal values switches and requests take, with a one-line summary each: their completion descriptions
   (--list=values) and `glava help WORD` pages. `owner` is a switch (--color) or a request (setopacity); `example`
   is a command that uses the value (NULL: made from the owner). Modules and BOOL's true and false are added where
   they are listed (each_value), backends only when this build has them. Every choice of a request in
   cli_requests needs its row here (tests/help.bats). */
struct cli_value {
    const char* owner;
    const char* word;
    const char* desc;
    const char* example;
};

static const struct cli_value cli_values[] = {
    { "--color",      "auto",       "Color when stdout is a terminal and NO_COLOR is unset", "glava --color=auto --help" },
    { "--color",      "always",     "Always color the help, in a pipe too", "glava --color=always --help | less -R" },
    { "--color",      "never",      "Never color the help", "glava --color=never --help" },
    { "--completion", "zsh",        "The zsh completion script, _glava", "glava completion zsh" },
    { "--completion", "bash",       "The bash completion script", "glava completion bash" },
    { "--completion", "fish",       "The fish completion script", "glava completion fish" },
    { "--list",       "modules",    "The modules: NAME and where it is (user or system)", NULL },
    { "--list",       "requests",   "The requests: NAME, arguments, values and description", NULL },
    { "--list",       "backends",   "This build's window backends, the default marked", NULL },
    { "--list",       "audio",      "This build's audio backends, the default marked", NULL },
    { "--list",       "types",      "The GLSL types --pipe=BIND:TYPE takes", NULL },
    { "--list",       "entries",    "The entry files -e loads: NAME and where it is", NULL },
    { "--list",       "options",    "The switches: long and short form, argument, description", NULL },
    { "--list",       "defines",    "The settings of -m's module: NAME, value and comment", "glava --list=defines -m bars" },
    { "--list",       "monitors",   "The X display's monitors: NAME, geometry and primary", NULL },
    { "--list",       "topics",     "The topics glava help explains, with their summaries", NULL },
    { "--list",       "values",     "The values switches and requests take: OWNER, WORD, summary", NULL },
    { "--backend",    "glx",        "OpenGL windows through GLX, X11's own", "glava -b glx" },
    { "--backend",    "glfw",       "OpenGL windows through GLFW (the legacy backend)", "glava -b glfw" },
    { "--audio",      "pulseaudio", "PulseAudio, or PipeWire's PulseAudio server", "glava -a pulseaudio" },
    { "--audio",      "fifo",       "Audio from a FIFO, as MPD's fifo output writes it (setfifoformat)",
      "glava -a fifo -s /tmp/mpd.fifo" },
    { "--pipe",       "int",        "A whole number", "glava --pipe=count:int" },
    { "--pipe",       "float",      "A number", "glava -m bars --pipe=amplify:float" },
    { "--pipe",       "bool",       "true or false", "glava --pipe=enabled:bool" },
    { "--pipe",       "vec2",       "Two numbers, comma separated", "glava --pipe=offset:vec2" },
    { "--pipe",       "vec3",       "Three numbers, comma separated", "glava --pipe=tint:vec3" },
    { "--pipe",       "vec4",       "Four numbers or #rrggbbaa: a color (the default type)", "glava --pipe=fg:vec4" },
    { "--monitor",    "primary",    "The primary monitor", "glava --monitor=primary" },
    { "--monitor",    "none",       "The whole X screen, not one monitor", "glava --monitor=none" },
    { "setopacity",   "native",     "Transparent through the compositor (needs one running)", NULL },
    { "setopacity",   "xroot",      "Copy the root window's background behind the visualizer", NULL },
    { "setopacity",   "none",       "An opaque window", NULL },
    { "setchannel",   "both",       "Each side shows its own channel", NULL },
    { "setchannel",   "left",       "Both sides show the left channel", NULL },
    { "setchannel",   "right",      "Both sides show the right channel", NULL },
    { "setchannel",   "mono",       "Both sides show the average of the two channels", NULL },
    { "setfullscreencheck", "true",    "Pause while a fullscreen window is focused, on any monitor", NULL },
    { "setfullscreencheck", "false",   "Draw whatever window is focused", NULL },
    { "setfullscreencheck", "covered", "Pause only while the fullscreen window covers all of GLava's", NULL },
    { "setmonitor",   "primary",    "The primary monitor", NULL },
    { "setmonitor",   "none",       "The whole X screen, not one monitor", NULL },
    { "setxwintype",  "desktop",    "A desktop window, under every other window", NULL },
    { "setxwintype",  "dock",       "A dock window, as panels are", NULL },
    { "setxwintype",  "toolbar",    "A toolbar window", NULL },
    { "setxwintype",  "menu",       "A menu window", NULL },
    { "setxwintype",  "utility",    "A utility window", NULL },
    { "setxwintype",  "splash",     "A splash screen", NULL },
    { "setxwintype",  "dialog",     "A dialog window", NULL },
    { "setxwintype",  "normal",     "A normal application window", NULL },
    { "setxwintype",  "!",          "Unmanaged: the window manager leaves the window alone", NULL },
    { "addxwinstate", "modal",      "A modal dialog", NULL },
    { "addxwinstate", "sticky",     "On every workspace", NULL },
    { "addxwinstate", "maximized_vert", "Maximized vertically", NULL },
    { "addxwinstate", "maximized_horz", "Maximized horizontally", NULL },
    { "addxwinstate", "shaded",     "Rolled up to its title bar", NULL },
    { "addxwinstate", "skip_taskbar", "Left out of taskbars", NULL },
    { "addxwinstate", "skip_pager", "Left out of pagers", NULL },
    { "addxwinstate", "hidden",     "Hidden (minimized)", NULL },
    { "addxwinstate", "fullscreen", "Fullscreen", NULL },
    { "addxwinstate", "above",      "Above the other windows", NULL },
    { "addxwinstate", "below",      "Below the other windows", NULL },
    { "addxwinstate", "demands_attention", "Asking for attention (urgent)", NULL },
    { "addxwinstate", "focused",    "Focused", NULL },
    { "addxwinstate", "pinned",     "Pinned: on every workspace, as sticky", NULL },
    { "setsource",    "auto",       "The default PulseAudio output's monitor", NULL },
    { "setswap",      "0",          "No vsync: swap the buffers at once", NULL },
    { "setswap",      "1",          "Vsync: wait for one refresh per frame", NULL },
    { "setframerate", "0",          "No frame limiter", NULL },
    { "setreference", "0",          "Sizes in pixels (the default)", NULL },
    { "setreference", "1080",       "Sizes written for a window 1080 pixels high", NULL },
    { "setreference", "1440",       "Sizes written for a window 1440 pixels high", NULL },
    { "setidle",      "3",          "Pause after 3 seconds of silence (the default)", NULL },
    { "setautogain",  "0",          "No automatic gain (the default)", NULL },
    { "setautogain",  "0.5",        "Keep the peak at half the range", NULL },
    { "setautogainattack",  "0.1",  "Lower the gain within 0.1 seconds of a louder input", NULL },
    { "setautogainrelease", "4",    "Raise the gain over 4 seconds as the input gets quieter", NULL },
    { "setsamplerate", "22050",     "22.05 kHz", NULL },
    { "setsamplerate", "44100",     "44.1 kHz, as on a CD", NULL },
    { "setsamplerate", "48000",     "48 kHz", NULL },
    { "setfifoformat", "s16",       "16-bit integers (the default)", NULL },
    { "setfifoformat", "s24",       "24-bit integers in three bytes, little-endian", NULL },
    { "setfifoformat", "s24_32",    "24-bit integers in four bytes, as MPD's format 24 writes them", NULL },
    { "setfifoformat", "s32",       "32-bit integers", NULL },
    { "setfifoformat", "float",     "32-bit floats from -1 to 1", NULL },
    { "setfifochannels", "1",       "One channel, shown on both sides", NULL },
    { "setfifochannels", "2",       "Left and right (the default)", NULL },
    { "setlatency",   "0",          "One read at a time, a few milliseconds (the default)", NULL },
    { "setlatency",   "20",         "20 ms fragments: less CPU with PipeWire", NULL },
    { "setlatency",   "30",         "30 ms fragments: less CPU with PipeWire", NULL },
    { "setsamplesize", "512",       "128 frames per read: a higher update rate", NULL },
    { "setsamplesize", "1024",      "256 frames per read (rc.glsl's value)", NULL },
    { "setsamplesize", "2048",      "512 frames per read: a lower update rate", NULL },
};

/* An example for the requests that take no fixed values: the argument and what it does */
static const struct {
    const char* name;
    const char* value;
    const char* what;
} request_samples[] = {
    { "mod",              "radial",        "Load the radial module" },
    { "setbg",            "00000080",      "A half transparent black background (with setopacity native)" },
    { "setbgf",           "0 0 0 0.5",     "The same background, as floats" },
    { "settesteval",      "55000055",      "The color the pixel test expects (debug builds)" },
    { "setversion",       "3 3",           "Ask for an OpenGL 3.3 context" },
    { "setshaderversion", "330",           "Compile the shaders as GLSL 3.30" },
    { "setgeometry",      "0 0 1920 1080", "A full HD window at the top left" },
    { "settitle",         "GLava",         "Title the window GLava" },
    { "setbufsize",       "4096",          "Process the last 4096 samples" },
    { "setbufscale",      "1",             "Leave the buffer at its size" },
    { "setavgframes",     "5",             "Average over 5 frames (the default)" },
    { "setgravitystep",   "4.2",           "Let the bars fall 4.2 per second (the default)" },
    { "setsmoothfactor",  "0.025",         "The default smoothing factor" },
    { "setsmooth",        "0.01",          "The default smoothing amount" },
    { "setsmoothratio",   "4",             "The default smoothing ratio" },
    { "setfftscale",      "10.2",          "The FFT output scale rc.glsl uses" },
    { "setfftcutoff",     "0.3",           "The FFT cutoff rc.glsl uses" },
    { "timecycle",        "60",            "Wrap the time uniform every 60 seconds (the default)" },
};

/* The installed modules: a one-line summary and a paragraph for `glava help MODULE` */
static const struct {
    const char* name;
    const char* summary;
    const char* desc;
} module_docs[] = {
    { "bars", "Bars along the window, one per frequency band",
      "A bar for each frequency band, as tall as the band is loud. BAR_WIDTH and BAR_GAP size the bars, AMPLIFY "
      "scales them, PALETTE and COLOR_MODE color them; MIRROR_YX 1 draws them along the window's height." },
    { "circle", "A ring whose outline follows the spectrum",
      "A ring of C_RADIUS pixels whose outline the spectrum pushes out around it, growing with the bass "
      "(BASS_PULSE); OUTLINE and INNER color it from PALETTE as COLOR_MODE says." },
    { "graph", "A filled graph of the spectrum",
      "The spectrum as a filled graph from the window's edge, scaled by VSCALE and colored from PALETTE as "
      "COLOR_MODE says; MIRROR_YX 1 draws it along the window's height." },
    { "halo", "A ring with particles rising off it and smoke drifting out",
      "A ring with particles rising off it, each as bright as the spectrum at its angle, and smoke drifting "
      "outward. It keeps no state between frames, so it runs wherever the others do; its glow (BLOOM) is on by "
      "default." },
    { "radial", "Bars around a circle, pointing outward",
      "NBARS bars around a center circle of C_RADIUS pixels, each as long as its band is loud; the circle grows "
      "with the bass (BASS_PULSE)." },
    { "vu", "Two VU meters, the left and the right channel",
      "Two VU meters, left and right, side by side (above each other in a window taller than wide). STYLE NEEDLE "
      "draws analog dials, LEDS segmented ladders; 0 VU is VU_REFERENCE dBFS." },
    { "waterfall", "The spectrum's history, scrolling away",
      "Each moment's spectrum is a row colored by how loud each frequency was, and the rows move on at SCROLL_SPEED "
      "pixels a second: falling from the top, rising with FLIP 1, or a spectrogram running sideways with MIRROR_YX 1. "
      "PALETTE and COLOR_MODE color it, GAIN brightens it." },
    { "wave", "The waveform as a line across the window",
      "The audio's waveform as a line across the middle, MIN_THICKNESS to MAX_THICKNESS thick, colored from "
      "BASE_COLOR and PALETTE, and brighter by BRIGHTEN a pixel from the middle; MIRROR_YX 1 draws it down the "
      "middle." },
    { "test", "The pixel test's module (glava --run-tests, debug builds)",
      "The module GLava's own pixel test renders with test_rc.glsl; debug builds run it with --run-tests." },
};

bool cli_parse_color(const char* arg, enum cli_color* out) {
    if      (!strcmp(arg, "auto"))   *out = CLI_COLOR_AUTO;
    else if (!strcmp(arg, "always")) *out = CLI_COLOR_ALWAYS;
    else if (!strcmp(arg, "never"))  *out = CLI_COLOR_NEVER;
    else return false;
    return true;
}

static bool env_set(const char* name) {
    const char* v = getenv(name);
    return v && *v && strcmp(v, "0");
}

bool cli_use_color(enum cli_color mode, FILE* stream) {
    switch (mode) {
        case CLI_COLOR_ALWAYS: return true;
        case CLI_COLOR_NEVER:  return false;
        default: break;
    }
    const char* no = getenv("NO_COLOR");
    if (no && *no) return false;
    if (env_set("CLICOLOR_FORCE") || env_set("FORCE_COLOR")) return true;
    return isatty(fileno(stream));
}

/* Window backends compiled into this build, in preference order */
static size_t window_backends(const char** names, const char** def) {
    size_t n = 0;
    *def = NULL;
    #ifdef GLAVA_GLX
    names[n++] = "glx";
    if (getenv("DISPLAY")) *def = "glx";
    #endif
    #ifdef GLAVA_GLFW
    names[n++] = "glfw";
    if (!*def) *def = "glfw";
    #endif
    return n;
}

/* Modules: directories in the shader paths holding at least `1.frag`.
   The user directory shadows the system one, as at load time. */
#define MAX_MODULES 128

struct module_entry {
    char name[256]; /* printed with %.255s: GCC takes an array of these for one long string (-Wformat-truncation) */
    const char* origin;
};

static int module_cmp(const void* a, const void* b) {
    return strcmp(((const struct module_entry*) a)->name, ((const struct module_entry*) b)->name);
}

#define MAX_SEARCH_DIRS 32

/* The user directory, then the system directories GLava can load from, in search order;
   returns the count. A system directory before the last (the install path, the fallback for
   everything) is only used as the entry directory, so it counts only with an rc.glsl. */
static size_t search_dirs(const struct cli_paths* paths, const char* dirs[MAX_SEARCH_DIRS]) {
    size_t n = 0;
    dirs[n++] = paths->user;
    if (paths->system_dirs) {
        for (size_t t = 0; paths->system_dirs[t] && n < MAX_SEARCH_DIRS; ++t) {
            const char* d = paths->system_dirs[t];
            if (paths->system_dirs[t + 1]) {
                size_t sz = strlen(d) + sizeof("/rc.glsl");
                char rc[sz];
                snprintf(rc, sz, "%s/rc.glsl", d);
                if (access(rc, R_OK))
                    continue;
            }
            dirs[n++] = d;
        }
    } else
        dirs[n++] = paths->system;
    return n;
}

static size_t find_modules(const struct cli_paths* paths, struct module_entry* out) {
    const char* dirs[MAX_SEARCH_DIRS];
    size_t ndirs = search_dirs(paths, dirs);
    size_t n = 0;
    for (size_t d = 0; d < ndirs; ++d) {
        if (!dirs[d]) continue;
        DIR* dir = opendir(dirs[d]);
        if (!dir) continue;
        struct dirent* e;
        while ((e = readdir(dir)) != NULL && n < MAX_MODULES) {
            if (e->d_name[0] == '.' || strlen(e->d_name) >= sizeof(out->name))
                continue;
            size_t sz = strlen(dirs[d]) + strlen(e->d_name) + 9;
            char frag[sz];
            snprintf(frag, sz, "%s/%s/1.frag", dirs[d], e->d_name);
            struct stat st;
            if (stat(frag, &st) || !S_ISREG(st.st_mode))
                continue;
            bool dup = false;
            for (size_t t = 0; t < n; ++t)
                if (!strcmp(out[t].name, e->d_name)) { dup = true; break; }
            if (dup) continue;
            strcpy(out[n].name, e->d_name);
            out[n].origin = d == 0 ? "user" : "system";
            ++n;
        }
        closedir(dir);
    }
    qsort(out, n, sizeof(*out), module_cmp);
    return n;
}

/* True when `path` contains a `#request mod` line: entry files select a
   module, included parameter files (smooth_parameters.glsl) do not. */
static bool selects_module(const char* path) {
    FILE* in = fopen(path, "r");
    if (!in) return false;
    char line[512];
    bool found = false;
    while (!found && fgets(line, sizeof(line), in)) {
        const char* p = line;
        while (*p == ' ' || *p == '\t') ++p;
        if (strncmp(p, "#request", 8)) continue;
        p += 8;
        while (*p == ' ' || *p == '\t') ++p;
        found = !strncmp(p, "mod", 3) && (p[3] == ' ' || p[3] == '\t');
    }
    fclose(in);
    return found;
}

/* Entry files: *.glsl at the top of the shader paths that select a module,
   except module configs (NAME.glsl next to a NAME/ module) and env_*.glsl. */
static void list_entries(FILE* f, const struct cli_paths* paths) {
    const char* dirs[MAX_SEARCH_DIRS];
    size_t ndirs = search_dirs(paths, dirs);
    char seen[64][256];
    size_t n = 0;
    for (size_t d = 0; d < ndirs; ++d) {
        if (!dirs[d]) continue;
        DIR* dir = opendir(dirs[d]);
        if (!dir) continue;
        struct dirent* e;
        while ((e = readdir(dir)) != NULL && n < 64) {
            size_t len = strlen(e->d_name);
            if (len < 6 || len >= 256 || strcmp(e->d_name + len - 5, ".glsl")
                || !strncmp(e->d_name, "env_", 4))
                continue;
            size_t sz = strlen(dirs[d]) + len + 2;
            char mod[sz];
            snprintf(mod, sz, "%s/%.*s", dirs[d], (int) (len - 5), e->d_name);
            struct stat st;
            if (!stat(mod, &st) && S_ISDIR(st.st_mode))
                continue;
            snprintf(mod, sz, "%s/%s", dirs[d], e->d_name);
            if (!selects_module(mod))
                continue;
            bool dup = false;
            for (size_t t = 0; t < n; ++t)
                if (!strcmp(seen[t], e->d_name)) { dup = true; break; }
            if (dup) continue;
            strcpy(seen[n++], e->d_name);
            fprintf(f, "%s\t%s\n", e->d_name, d == 0 ? "user" : "system");
        }
        closedir(dir);
    }
}

/* Append `s` (len bytes) to the growing string *buf, a space between pieces, a leading '*' (a block comment's
   continuation lines) and surrounding blanks dropped */
static void append_text(char** buf, size_t* len, const char* s, size_t n) {
    while (n && (*s == ' ' || *s == '\t')) { ++s; --n; }
    if (n && *s == '*' && (n == 1 || s[1] != '/')) { ++s; --n; }
    while (n && (*s == ' ' || *s == '\t')) { ++s; --n; }
    while (n && (s[n - 1] == ' ' || s[n - 1] == '\t' || s[n - 1] == '\n' || s[n - 1] == '\r')) --n;
    if (!n) return;
    char* grown = realloc(*buf, *len + n + 2);
    if (!grown) return;
    *buf = grown;
    if (*len) (*buf)[(*len)++] = ' ';
    for (size_t t = 0; t < n; ++t)
        (*buf)[(*len)++] = s[t] == '\t' ? ' ' : s[t];
    (*buf)[*len] = '\0';
}

/* --list=defines: each #define in the module's settings file (MODULE.glsl in the first shader directory that has
   it, as glava loads it) as NAME, value and the comment above it, one line each. A comment covers the defines
   under it until a blank line or other code; a value continued with '\' is joined. False without the file. */
static bool list_defines(FILE* f, const char* module, const struct cli_paths* paths) {
    const char* dirs[MAX_SEARCH_DIRS];
    size_t ndirs = search_dirs(paths, dirs);
    FILE* in = NULL;
    for (size_t d = 0; d < ndirs && !in; ++d) {
        if (!dirs[d]) continue;
        size_t sz = strlen(dirs[d]) + strlen(module) + sizeof("/.glsl");
        char path[sz];
        snprintf(path, sz, "%s/%s.glsl", dirs[d], module);
        in = fopen(path, "r");
    }
    if (!in) return false;
    char* line = NULL, * comment = NULL;
    size_t cap = 0, clen = 0;
    bool in_block = false, after_comment = false; /* after_comment: the last line was a // comment */
    while (getline(&line, &cap, in) >= 0) {
        bool was_comment = after_comment;
        after_comment = false;
        const char* p = line;
        while (*p == ' ' || *p == '\t') ++p;
        if (in_block) {
            const char* end = strstr(p, "*/");
            append_text(&comment, &clen, p, end ? (size_t) (end - p) : strlen(p));
            in_block = !end;
        } else if (*p == '\n' || *p == '\r' || *p == '\0') {
            clen = 0; /* a blank line ends what a comment covers */
        } else if (!strncmp(p, "/*", 2)) {
            clen = 0;
            p += 2;
            const char* end = strstr(p, "*/");
            append_text(&comment, &clen, p, end ? (size_t) (end - p) : strlen(p));
            in_block = !end;
        } else if (!strncmp(p, "//", 2)) {
            if (!was_comment) clen = 0; /* a new comment, unless it continues the one on the line above */
            append_text(&comment, &clen, p + 2, strlen(p + 2));
            after_comment = true;
        } else if (!strncmp(p, "#define", 7) && (p[7] == ' ' || p[7] == '\t')) {
            p += 7;
            while (*p == ' ' || *p == '\t') ++p;
            size_t nl = 0;
            while (p[nl] == '_' || (p[nl] >= 'a' && p[nl] <= 'z') || (p[nl] >= 'A' && p[nl] <= 'Z')
                   || (nl && p[nl] >= '0' && p[nl] <= '9'))
                ++nl;
            if (!nl || nl >= 128) continue;
            char name[128];
            memcpy(name, p, nl); /* getline may move the line when a value continues */
            name[nl] = '\0';
            char* value = NULL;
            size_t vlen = 0;
            const char* v = p + nl;
            for (;;) {
                size_t vl = strlen(v);
                while (vl && (v[vl - 1] == '\n' || v[vl - 1] == '\r')) --vl;
                bool more = vl && v[vl - 1] == '\\';
                append_text(&value, &vlen, v, more ? vl - 1 : vl);
                if (!more || getline(&line, &cap, in) < 0) break;
                v = line;
            }
            fprintf(f, "%s\t%s\t%s\n", name, value ? value : "", clen ? comment : "");
            free(value);
        } else {
            clen = 0;
        }
    }
    free(line);
    free(comment);
    fclose(in);
    return true;
}

/* Audio backend names, the default first: the order they register in depends on the compiler */
static size_t audio_backends(const char** names, size_t max, const char* def) {
    size_t n = 0;
    for (size_t t = 0; t < audio_impls_idx && n < max; ++t)
        if (def && !strcmp(audio_impls[t]->name, def)) names[n++] = audio_impls[t]->name;
    for (size_t t = 0; t < audio_impls_idx && n < max; ++t)
        if (!def || strcmp(audio_impls[t]->name, def)) names[n++] = audio_impls[t]->name;
    return n;
}

/* ---- help-format v1 ------------------------------------------------------------------------------------------

   `glava --help`, `glava SUB --help` and `glava help TOPIC` share one layout: line 1 `NAME - summary`, then the
   sections in a fixed order (Usage, Description, Commands, Arguments, Switches, Environment, Files, Examples,
   See also), headings at column 0, bodies indented 2. Two-column tables wrap their descriptions in one column.
   The width comes from FZF_PREVIEW_COLUMNS, COLUMNS or the terminal (at most 100; 80 without any). Colors (bold
   headings, one accent for commands, switches and literal words, dim placeholders and defaults) never move a
   column. Nothing here writes a file or connects to the X display. */

struct palette {
    const char* bold, * bold_off, * accent, * accent_off, * dim, * dim_off;
};

static const struct palette palette_color = {
    "\033[1m", "\033[22m", "\033[38;2;85;187;221m", "\033[39m", "\033[2m", "\033[22m"
};

static const struct palette palette_plain = { "", "", "", "", "", "" };

struct doc {
    FILE*                 f;
    const struct palette* c;
    int                   width;
};

static int help_width(FILE* stream) {
    static const char* const vars[] = { "FZF_PREVIEW_COLUMNS", "COLUMNS" };
    int w = 0;
    for (size_t t = 0; t < ARRAY_LEN(vars) && w <= 0; ++t) {
        const char* v = getenv(vars[t]);
        if (v && *v) w = atoi(v);
    }
    if (w <= 0) {
        struct winsize ws;
        if (isatty(fileno(stream)) && !ioctl(fileno(stream), TIOCGWINSZ, &ws) && ws.ws_col > 0)
            w = ws.ws_col;
    }
    if (w <= 0)  w = 80;
    if (w > 100) w = 100;
    if (w < 40)  w = 40;
    return w;
}

static void doc_init(struct doc* d, FILE* f, bool color) {
    d->f     = f;
    d->c     = color ? &palette_color : &palette_plain;
    d->width = help_width(f);
}

/* Columns a UTF-8 string of n bytes takes: one per character */
static int text_cols(const char* s, size_t n) {
    int w = 0;
    for (size_t t = 0; t < n; ++t)
        if (((unsigned char) s[t] & 0xC0) != 0x80) ++w;
    return w;
}

/* Where the next word goes: the column, the indent a wrapped line starts at, and whether the line holds no word
   yet */
struct cursor {
    int  col, indent;
    bool fresh;
};

/* Print the words of `text` at the cursor, wrapping at the width; a newline in `text` starts a new line, two a
   blank one. `on`/`off` go around each word. */
static void put_words(struct doc* d, struct cursor* k, const char* text, const char* on, const char* off) {
    const char* p = text;
    while (*p) {
        if (*p == ' ') { ++p; continue; }
        if (*p == '\n') {
            while (*p == '\n') { fputc('\n', d->f); ++p; }
            fprintf(d->f, "%*s", k->indent, "");
            k->col   = k->indent;
            k->fresh = true;
            continue;
        }
        size_t n = strcspn(p, " \n");
        int    w = text_cols(p, n);
        if (!k->fresh && k->col + 1 + w > d->width) {
            fprintf(d->f, "\n%*s", k->indent, "");
            k->col   = k->indent;
            k->fresh = true;
        }
        if (!k->fresh) {
            fputc(' ', d->f);
            ++k->col;
        }
        fprintf(d->f, "%s%.*s%s", on, (int) n, p, off);
        k->col  += w;
        k->fresh = false;
        p       += n;
    }
}

static void put_title(struct doc* d, const char* name, const char* summary) {
    fprintf(d->f, "%s%s%s - %s\n", d->c->bold, name, d->c->bold_off, summary);
}

static void put_section(struct doc* d, const char* name) {
    fprintf(d->f, "\n%s%s:%s\n", d->c->bold, name, d->c->bold_off);
}

static void put_para(struct doc* d, const char* text) {
    struct cursor k = { 2, 2, true };
    fputs("  ", d->f);
    put_words(d, &k, text, "", "");
    fputc('\n', d->f);
}

static void put_usage(struct doc* d, const char* line) {
    fprintf(d->f, "  %s\n", line);
}

/* An UPPERCASE word is a placeholder (REQUEST, NAME=VALUE's parts) */
static bool is_placeholder(const char* s, size_t n) {
    bool upper = false;
    for (size_t t = 0; t < n; ++t) {
        if (s[t] >= 'a' && s[t] <= 'z') return false;
        if (s[t] >= 'A' && s[t] <= 'Z') upper = true;
    }
    return upper;
}

/* A table's left column: words in the accent color, placeholders dim (all accent when `literal`: environment
   variables and paths), punctuation ([ ] = , | :) plain */
static void put_left(struct doc* d, const char* left, bool literal) {
    const char* p = left;
    while (*p) {
        size_t n = strcspn(p, "[]=,|: ");
        if (literal) n = strcspn(p, ", ");
        if (n == 0) {
            fputc(*p++, d->f);
            continue;
        }
        bool ph = !literal && is_placeholder(p, n);
        fprintf(d->f, "%s%.*s%s", ph ? d->c->dim : d->c->accent, (int) n, p, ph ? d->c->dim_off : d->c->accent_off);
        p += n;
    }
}

/* The description column of a table: two past its longest left column, but a left column longer than a third
   of the width puts its description on the next line instead of pushing the column out */
static int table_col(struct doc* d, const char* const* lefts, size_t n) {
    int cap = d->width / 3, longest = 0;
    for (size_t t = 0; t < n; ++t) {
        int w = text_cols(lefts[t], strlen(lefts[t]));
        if (w <= cap && w > longest) longest = w;
    }
    return 2 + longest + 2;
}

/* One table row; `tail` (allowed values, defaults) goes after the description, dim in parentheses */
static void put_row(struct doc* d, int col, const char* left, bool literal, const char* desc, const char* tail) {
    fputs("  ", d->f);
    put_left(d, left, literal);
    int w = 2 + text_cols(left, strlen(left));
    if (w + 2 > col) fprintf(d->f, "\n%*s", col, "");
    else             fprintf(d->f, "%*s", col - w, "");
    struct cursor k = { col, col, true };
    put_words(d, &k, desc, "", "");
    if (tail && *tail) {
        size_t sz = strlen(tail) + 3;
        char   buf[sz];
        snprintf(buf, sz, "(%s)", tail);
        put_words(d, &k, buf, d->c->dim, d->c->dim_off);
    }
    fputc('\n', d->f);
}

static void put_example(struct doc* d, const char* cmd, const char* what) {
    fprintf(d->f, "  %s%s%s\n", d->c->accent, cmd, d->c->accent_off);
    struct cursor k = { 6, 6, true };
    fputs("      ", d->f);
    put_words(d, &k, what, "", "");
    fputc('\n', d->f);
}

/* ---- the data behind the pages ---- */

static const char* module_summary(const char* name, const char* origin, char* buf, size_t sz) {
    for (size_t t = 0; t < ARRAY_LEN(module_docs); ++t)
        if (!strcmp(module_docs[t].name, name))
            return module_docs[t].summary;
    snprintf(buf, sz, "A module in the %s shader directory", origin);
    return buf;
}

/* `s` with its first letter capitalized, into buf */
static const char* capitalized(const char* s, char* buf, size_t sz) {
    snprintf(buf, sz, "%s", s);
    if (buf[0] >= 'a' && buf[0] <= 'z') buf[0] = (char) (buf[0] - 'a' + 'A');
    return buf;
}

/* A one-line summary of a longer text (a setting's comment): its first sentence, capitalized, without the final
   period, cut at a clause or a word to at most 70 characters */
static const char* summarize(const char* text, char* buf, size_t sz) {
    size_t n = 0;
    while (text[n] && !(text[n] == '.' && (text[n + 1] == ' ' || !text[n + 1]))) ++n;
    if (n >= sz) n = sz - 1;
    memcpy(buf, text, n);
    buf[n] = '\0';
    if (buf[0] >= 'a' && buf[0] <= 'z') buf[0] = (char) (buf[0] - 'a' + 'A');
    if (n <= 70) return buf;
    /* the last clause break (; : or a comma) before column 70, else the last space */
    size_t cut = 0;
    for (size_t t = 20; t < 70; ++t)
        if ((buf[t] == ';' || buf[t] == ':' || buf[t] == ',') && buf[t + 1] == ' ') cut = t;
    if (!cut)
        for (size_t t = 70; t > 0 && !cut; --t)
            if (buf[t] == ' ') cut = t;
    if (cut) buf[cut] = '\0';
    else     buf[70] = '\0';
    /* an opening parenthesis left without its close would read as a mistake */
    char* open = strrchr(buf, '(');
    if (open && !strchr(open, ')')) {
        while (open > buf && open[-1] == ' ') --open;
        *open = '\0';
    }
    return buf;
}

/* A literal value with its owner and summary; `each_value` collects them */
struct value_row {
    char owner[64];
    char word[256];
    char summary[160];
    char example[320];
};

struct value_list {
    struct value_row* rows;
    size_t            n, cap;
};

static void add_value(struct value_list* l, const char* owner, const char* word, const char* summary,
                      const char* example) {
    if (l->n == l->cap) {
        size_t cap = l->cap ? l->cap * 2 : 128;
        struct value_row* grown = realloc(l->rows, cap * sizeof(*grown));
        if (!grown) return;
        l->rows = grown;
        l->cap  = cap;
    }
    struct value_row* r = &l->rows[l->n++];
    snprintf(r->owner,   sizeof(r->owner),   "%s", owner);
    snprintf(r->word,    sizeof(r->word),    "%s", word);
    snprintf(r->summary, sizeof(r->summary), "%s", summary ? summary : "");
    snprintf(r->example, sizeof(r->example), "%s", example ? example : "");
}

static const struct cli_value* static_value(const char* owner, const char* word) {
    for (size_t t = 0; t < ARRAY_LEN(cli_values); ++t)
        if (!strcmp(cli_values[t].owner, owner) && !strcmp(cli_values[t].word, word))
            return &cli_values[t];
    return NULL;
}

/* The command a value's page shows when its row names none: `glava -r 'REQUEST WORD'` for a request */
static void value_example(const char* owner, const char* word, const char* example, char* buf, size_t sz) {
    if (example)
        snprintf(buf, sz, "%s", example);
    else if (!strcmp(owner, "--list"))
        snprintf(buf, sz, "glava --list=%s", word);
    else if (owner[0] == '-')
        snprintf(buf, sz, "glava %s=%s", owner, word);
    else
        snprintf(buf, sz, "glava -r '%s %s'", owner, word);
}

static void add_static(struct value_list* l, const struct cli_value* v, const char* suffix) {
    char ex[320], sum[200];
    value_example(v->owner, v->word, v->example, ex, sizeof(ex));
    snprintf(sum, sizeof(sum), "%s%s", v->desc, suffix ? suffix : "");
    add_value(l, v->owner, v->word, sum, ex);
}

static void add_modules(struct value_list* l, const struct cli_paths* paths) {
    static struct module_entry mods[MAX_MODULES];
    size_t n = find_modules(paths, mods);
    char   buf[160], ex[320];
    for (size_t t = 0; t < n; ++t) {
        const char* sum = module_summary(mods[t].name, mods[t].origin, buf, sizeof(buf));
        snprintf(ex, sizeof(ex), "glava -m %.255s", mods[t].name);
        add_value(l, "--force-mod", mods[t].name, sum, ex);
    }
    for (size_t t = 0; t < n; ++t) {
        const char* sum = module_summary(mods[t].name, mods[t].origin, buf, sizeof(buf));
        snprintf(ex, sizeof(ex), "glava -r 'mod %.255s'", mods[t].name);
        add_value(l, "mod", mods[t].name, sum, ex);
    }
}

/* Every value: the switches' in help order (backends this build has, the default marked), then each request's
   choices in request order (true and false for BOOL, the modules for mod) */
static void each_value(struct value_list* l, const char* audio_default, const struct cli_paths* paths) {
    const char* names[8], * def;
    for (size_t t = 0; t < ARRAY_LEN(cli_values); ++t) {
        const struct cli_value* v = &cli_values[t];
        if (v->owner[0] != '-') continue;
        if (!strcmp(v->owner, "--backend")) {
            size_t n = window_backends(names, &def);
            bool   has = false;
            for (size_t i = 0; i < n; ++i) has |= !strcmp(names[i], v->word);
            if (!has) continue;
            add_static(l, v, def && !strcmp(def, v->word) ? " (default)" : NULL);
        } else if (!strcmp(v->owner, "--audio")) {
            size_t n = audio_backends(names, 8, audio_default);
            bool   has = false;
            for (size_t i = 0; i < n; ++i) has |= !strcmp(names[i], v->word);
            if (!has) continue;
            add_static(l, v, !strcmp(audio_default, v->word) ? " (default)" : NULL);
        } else
            add_static(l, v, NULL);
    }
    /* backends this build has without a row: listed, with no summary (tests/help.bats fails on it) */
    size_t n = audio_backends(names, 8, audio_default);
    for (size_t i = 0; i < n; ++i)
        if (!static_value("--audio", names[i])) add_value(l, "--audio", names[i], "", NULL);
    n = window_backends(names, &def);
    for (size_t i = 0; i < n; ++i)
        if (!static_value("--backend", names[i])) add_value(l, "--backend", names[i], "", NULL);
    add_modules(l, paths);
    for (size_t t = 0; t < ARRAY_LEN(cli_requests); ++t) {
        const struct cli_request* r = &cli_requests[t];
        if (!r->choices || !strcmp(r->name, "mod")) continue;
        char desc[200], sum[200], ex[320];
        capitalized(r->desc, desc, sizeof(desc));
        bool boolean = !strcmp(r->choices, BOOL_CHOICES);
        const char* p = r->choices;
        while (*p) {
            size_t len = strcspn(p, " ");
            char word[64];
            snprintf(word, sizeof(word), "%.*s", (int) len, p);
            p += len;
            while (*p == ' ') ++p;
            const struct cli_value* v = static_value(r->name, word);
            if (v)
                add_static(l, v, NULL);
            else if (boolean) {
                snprintf(sum, sizeof(sum), "%s: %s", !strcmp(word, "true") ? "On" : "Off", r->desc);
                snprintf(ex, sizeof(ex), "glava -r '%s %s'", r->name, word);
                add_value(l, r->name, word, sum, ex);
            } else
                add_value(l, r->name, word, "", NULL);
        }
    }
    for (size_t t = 0; t < ARRAY_LEN(cli_values); ++t) {
        /* rows for request values that are not among the request's choices: listed, so tests/help.bats sees them */
        const struct cli_value* v = &cli_values[t];
        if (v->owner[0] == '-') continue;
        const char* choices = cli_request_choices(v->owner);
        bool found = false;
        if (choices) {
            size_t wl = strlen(v->word);
            for (const char* p = choices; *p; ) {
                size_t len = strcspn(p, " ");
                found |= len == wl && !strncmp(p, v->word, wl);
                p += len;
                while (*p == ' ') ++p;
            }
        }
        if (!found) add_static(l, v, NULL);
    }
}

static const struct cli_command* find_command(const char* name) {
    for (size_t t = 0; t < ARRAY_LEN(cli_commands); ++t)
        if (!strcmp(cli_commands[t].name, name))
            return &cli_commands[t];
    return NULL;
}

bool cli_is_command(const char* name) {
    return find_command(name) != NULL;
}

static const struct cli_request* find_request(const char* name) {
    for (size_t t = 0; t < ARRAY_LEN(cli_requests); ++t)
        if (!strcmp(cli_requests[t].name, name))
            return &cli_requests[t];
    return NULL;
}

/* The summary of a word several owners give a value to: one owner's own, else what they share */
static const char* shared_summary(const struct value_list* l, const char* word, char* buf, size_t sz) {
    const struct value_row* first = NULL;
    size_t owners = 0;
    for (size_t t = 0; t < l->n; ++t) {
        if (strcmp(l->rows[t].word, word)) continue;
        if (!first) first = &l->rows[t];
        ++owners;
    }
    if (!first) return NULL;
    if (owners == 1) return first->summary;
    if (!strcmp(word, "true"))  return "Turns on a request that takes BOOL";
    if (!strcmp(word, "false")) return "Turns off a request that takes BOOL";
    size_t at = (size_t) snprintf(buf, sz, "A value of ");
    size_t i = 0;
    for (size_t t = 0; t < l->n && at < sz; ++t) {
        if (strcmp(l->rows[t].word, word)) continue;
        const char* sep = i == 0 ? "" : (i + 1 == owners ? " and " : ", ");
        at += (size_t) snprintf(buf + at, sz - at, "%s%s", sep, l->rows[t].owner);
        ++i;
    }
    if (at > 70) snprintf(buf, sz, "A value of %zu switches and requests", owners);
    return buf;
}

/* --list=topics: every word `glava help` explains (but module settings and entry files), with its summary */
static void list_topics(FILE* f, const char* audio_default, const struct cli_paths* paths) {
    char buf[200];
    for (size_t t = 0; t < ARRAY_LEN(cli_commands); ++t)
        fprintf(f, "%s\t%s\n", cli_commands[t].name, cli_commands[t].summary);
    static struct module_entry mods[MAX_MODULES];
    size_t mn = find_modules(paths, mods);
    for (size_t t = 0; t < mn; ++t)
        fprintf(f, "%s\t%s\n", mods[t].name, module_summary(mods[t].name, mods[t].origin, buf, sizeof(buf)));
    for (size_t t = 0; t < ARRAY_LEN(cli_requests); ++t)
        fprintf(f, "%s\t%s\n", cli_requests[t].name, capitalized(cli_requests[t].desc, buf, sizeof(buf)));
    struct value_list l = { 0 };
    each_value(&l, audio_default, paths);
    for (size_t t = 0; t < l.n; ++t) {
        const char* w = l.rows[t].word;
        bool seen = find_command(w) || find_request(w);
        for (size_t i = 0; i < mn && !seen; ++i) seen = !strcmp(mods[i].name, w);
        for (size_t i = 0; i < t && !seen; ++i) seen = !strcmp(l.rows[i].word, w);
        if (!seen) fprintf(f, "%s\t%s\n", w, shared_summary(&l, w, buf, sizeof(buf)));
    }
    free(l.rows);
}

static void list_values(FILE* f, const char* audio_default, const struct cli_paths* paths) {
    struct value_list l = { 0 };
    each_value(&l, audio_default, paths);
    for (size_t t = 0; t < l.n; ++t)
        fprintf(f, "%s\t%s\t%s\n", l.rows[t].owner, l.rows[t].word, l.rows[t].summary);
    free(l.rows);
}

/* `path` with $HOME shown as ~, into buf */
static const char* tilde(const char* path, char* buf, size_t sz) {
    const char* home = getenv("HOME");
    size_t hl = home ? strlen(home) : 0;
    if (hl > 1 && !strncmp(path, home, hl) && path[hl] == '/')
        snprintf(buf, sz, "~%s", path + hl);
    else
        snprintf(buf, sz, "%s", path);
    return buf;
}

/* A switch's left column: `-r, --request=REQUEST`, `--pipe[=BIND[:TYPE]]` */
static void option_left(const struct cli_option* o, char* buf, size_t sz) {
    size_t at = 0;
    if (o->short_name) at += (size_t) snprintf(buf, sz, "-%c, ", o->short_name);
    at += (size_t) snprintf(buf + at, sz - at, "--%s", o->long_name);
    if (o->arg)
        snprintf(buf + at, sz - at, o->opt_arg ? "[=%s]" : "=%s", o->arg);
}

/* What the help adds after a switch's description: its row's values, or what this build has */
static void option_values(const struct cli_option* o, const char* audio_default, const struct cli_paths* paths,
                          char* buf, size_t sz) {
    buf[0] = '\0';
    if (!o->values) return;
    if (*o->values) {
        snprintf(buf, sz, "%s", o->values);
        return;
    }
    const char* names[8], * def = NULL;
    size_t n = 0, at = 0;
    if (!strcmp(o->long_name, "backend")) {
        n = window_backends(names, &def);
    } else if (!strcmp(o->long_name, "audio")) {
        n = audio_backends(names, 8, audio_default);
        def = audio_default;
    } else if (!strcmp(o->long_name, "list")) {
        for (size_t t = 0; cli_list_kinds[t] && at < sz; ++t)
            at += (size_t) snprintf(buf + at, sz - at, "%s%s", t ? ", " : "", cli_list_kinds[t]);
        return;
    } else if (!strcmp(o->long_name, "config-dir")) {
        char tb[512];
        snprintf(buf, sz, "default: %s", tilde(paths->user ? paths->user : "~/.config/glava", tb, sizeof(tb)));
        return;
    } else if (!strcmp(o->long_name, "force-mod")) {
        static struct module_entry mods[MAX_MODULES];
        size_t mn = find_modules(paths, mods);
        for (size_t t = 0; t < mn && at < sz; ++t)
            at += (size_t) snprintf(buf + at, sz - at, "%s%s", t ? ", " : "", mods[t].name);
        return;
    }
    for (size_t t = 0; t < n && at < sz; ++t)
        at += (size_t) snprintf(buf + at, sz - at, "%s%s", t ? ", " : "", names[t]);
    if (def && at < sz) snprintf(buf + at, sz - at, "; default: %s", def);
}

static void put_switches(struct doc* d, const char* audio_default, const struct cli_paths* paths) {
    char lefts[ARRAY_LEN(cli_options)][64];
    const char* lp[ARRAY_LEN(cli_options)];
    size_t n = 0;
    for (size_t t = 0; t < ARRAY_LEN(cli_options); ++t) {
        option_left(&cli_options[t], lefts[n], sizeof(lefts[n]));
        lp[n] = lefts[n];
        ++n;
    }
    int col = table_col(d, lp, n);
    put_section(d, "Switches");
    size_t i = 0;
    for (size_t t = 0; t < ARRAY_LEN(cli_options); ++t) {
        const struct cli_option* o = &cli_options[t];
        char vals[512];
        option_values(o, audio_default, paths, vals, sizeof(vals));
        put_row(d, col, lp[i++], false, o->desc, vals);
    }
}

void cli_print_help(FILE* f, bool color, const char* audio_default, const struct cli_paths* paths) {
    struct doc d;
    doc_init(&d, f, color);
    put_title(&d, "glava", "Audio spectrum visualizer for X11, drawn by OpenGL shader modules");

    put_section(&d, "Usage");
    put_usage(&d, "glava [switches]");
    put_usage(&d, "glava help [TOPIC]");
    put_usage(&d, "glava completion zsh | bash | fish");

    put_section(&d, "Description");
    static struct module_entry mods[MAX_MODULES];
    size_t mn = find_modules(paths, mods);
    char desc[2048];
    size_t at = (size_t) snprintf(desc, sizeof(desc),
        "Draws PulseAudio or MPD FIFO input with OpenGL shader modules, in a window or on the desktop (-d). The "
        "configuration is GLSL: rc.glsl picks a module with #request mod and sets up the window and the audio "
        "with requests; -r adds requests, -D overrides a module's settings. Modules:");
    for (size_t t = 0; t < mn && at < sizeof(desc); ++t)
        at += (size_t) snprintf(desc + at, sizeof(desc) - at, "%s %s", t ? "," : "", mods[t].name);
    if (at < sizeof(desc))
        snprintf(desc + at, sizeof(desc) - at, ". Send SIGUSR1 to reload the configuration.");
    put_para(&d, desc);

    put_section(&d, "Commands");
    const char* cl[ARRAY_LEN(cli_commands)];
    for (size_t t = 0; t < ARRAY_LEN(cli_commands); ++t) cl[t] = cli_commands[t].name;
    int col = table_col(&d, cl, ARRAY_LEN(cli_commands));
    for (size_t t = 0; t < ARRAY_LEN(cli_commands); ++t)
        put_row(&d, col, cli_commands[t].name, true, cli_commands[t].summary, NULL);

    put_switches(&d, audio_default, paths);

    static const struct cli_row env[] = {
        { "NO_COLOR",        "Do not color the help, unless --color=always" },
        { "CLICOLOR_FORCE",  "Color the help when stdout is not a terminal too (or FORCE_COLOR)" },
        { "XDG_CONFIG_HOME", "Base of the user configuration directory" },
        { "XDG_CONFIG_DIRS", "System configuration directories, colon-separated (default: /etc/xdg)" },
        { "DISPLAY",         "The X display; glx is the default backend only when it is set" },
        { "GLAVA_WM_WAIT",   "Seconds to wait at startup for a window manager (default: 5)" },
    };
    put_section(&d, "Environment");
    const char* el[ARRAY_LEN(env)];
    for (size_t t = 0; t < ARRAY_LEN(env); ++t) el[t] = env[t].left;
    col = table_col(&d, el, ARRAY_LEN(env));
    for (size_t t = 0; t < ARRAY_LEN(env); ++t)
        put_row(&d, col, env[t].left, true, env[t].desc, NULL);

    /* one path per row, $HOME shown as ~ */
    char ub[512], sb[512], rc[600];
    snprintf(rc, sizeof(rc), "%s/rc.glsl", tilde(paths->user ? paths->user : "~/.config/glava", ub, sizeof(ub)));
    const char* system = tilde(paths->system ? paths->system : "/etc/xdg/glava", sb, sizeof(sb));
    put_section(&d, "Files");
    const char* fl[] = { rc, system };
    col = table_col(&d, fl, 2);
    put_row(&d, col, rc, true, "The user configuration; glava -C creates it", NULL);
    put_row(&d, col, system, true, "The installed shaders and their defaults", NULL);

    put_section(&d, "Examples");
    put_example(&d, "glava -d", "Run on the desktop with the configured module");
    put_example(&d, "glava -m radial -r 'setgeometry 0 0 1920 1080'", "The radial module in a full HD window");
    put_example(&d, "glava -a fifo -s /tmp/mpd.fifo", "Draw MPD's FIFO output");
    put_example(&d, "glava --list=requests", "Every request, with its arguments and values");
    put_example(&d, "glava -C", "Copy the installed config to the user directory to edit it");

    put_section(&d, "See also");
    put_para(&d, "glava(1), glava help TOPIC, glava --list=topics");
    fprintf(f, "\nRun glava SUB --help or glava help TOPIC for details.\n");
}

bool cli_print_command_help(FILE* f, bool color, const char* name) {
    const struct cli_command* c = find_command(name);
    if (!c) return false;
    struct doc d;
    doc_init(&d, f, color);
    char title[64];
    snprintf(title, sizeof(title), "glava %s", c->name);
    put_title(&d, title, c->summary);
    put_section(&d, "Usage");
    for (size_t t = 0; t < ARRAY_LEN(c->usage) && c->usage[t]; ++t)
        put_usage(&d, c->usage[t]);
    put_section(&d, "Description");
    put_para(&d, c->description);
    size_t na = 0;
    const char* al[ARRAY_LEN(c->args)];
    while (na < ARRAY_LEN(c->args) && c->args[na].left) { al[na] = c->args[na].left; ++na; }
    if (na) {
        put_section(&d, "Arguments");
        int col = table_col(&d, al, na);
        for (size_t t = 0; t < na; ++t)
            put_row(&d, col, c->args[t].left, false, c->args[t].desc, NULL);
    }
    put_section(&d, "Switches");
    const char* sl[] = { "-h, --help" };
    int col = table_col(&d, sl, 1);
    put_row(&d, col, sl[0], false, "Show this help and exit", NULL);
    fputs("  Global switches: glava --help\n", f);
    put_section(&d, "Examples");
    for (size_t t = 0; t < ARRAY_LEN(c->examples) && c->examples[t].cmd; ++t)
        put_example(&d, c->examples[t].cmd, c->examples[t].what);
    put_section(&d, "See also");
    put_para(&d, c->see_also);
    return true;
}

/* ---- topic pages ---- */

static void module_page(struct doc* d, const struct module_entry* m, const struct cli_paths* paths) {
    char buf[160], title[300], line[600];
    const char* desc = NULL;
    for (size_t t = 0; t < ARRAY_LEN(module_docs); ++t)
        if (!strcmp(module_docs[t].name, m->name)) desc = module_docs[t].desc;
    snprintf(title, sizeof(title), "glava %.255s", m->name);
    put_title(d, title, module_summary(m->name, m->origin, buf, sizeof(buf)));
    put_section(d, "Usage");
    snprintf(line, sizeof(line), "glava -m %.255s [switches]", m->name);
    put_usage(d, line);
    snprintf(line, sizeof(line), "#request mod %.255s", m->name);
    put_usage(d, line);
    put_section(d, "Description");
    char text[2048];
    snprintf(text, sizeof(text),
             "%s%sA module of the %s shader directory: its shaders are in %.255s/, its settings are the #defines in "
             "%.255s.glsl, which glava --list=defines -m %.255s lists and -D NAME=VALUE overrides (glava help NAME "
             "explains one).",
             desc ? desc : "", desc ? "\n\n" : "", m->origin, m->name, m->name, m->name);
    (void) paths;
    put_para(d, text);
    put_section(d, "Examples");
    snprintf(line, sizeof(line), "glava -m %.255s", m->name);
    snprintf(text, sizeof(text), "Draw the %.255s module in a window", m->name);
    put_example(d, line, text);
    snprintf(line, sizeof(line), "glava -m %.255s -d", m->name);
    snprintf(text, sizeof(text), "The %.255s module on the desktop", m->name);
    put_example(d, line, text);
    snprintf(line, sizeof(line), "glava --list=defines -m %.255s", m->name);
    snprintf(text, sizeof(text), "The settings of %.255s, with their values and comments", m->name);
    put_example(d, line, text);
}

static void request_page(struct doc* d, const struct cli_request* r, const struct value_list* l) {
    char buf[200], title[100], line[400], text[1024];
    snprintf(title, sizeof(title), "glava %s", r->name);
    put_title(d, title, capitalized(r->desc, buf, sizeof(buf)));
    bool shader = !strcmp(r->name, "transform") || !strcmp(r->name, "image") || !strcmp(r->name, "uniform");
    put_section(d, "Usage");
    snprintf(line, sizeof(line), "#request %s %s", r->name, r->args);
    put_usage(d, line);
    if (!shader) {
        snprintf(line, sizeof(line), "glava -r '%s %s'", r->name, r->args);
        put_usage(d, line);
    }
    put_section(d, "Description");
    if (shader)
        snprintf(text, sizeof(text),
                 "A request for a module's shaders: a #request %s line in a fragment shader. glava(1), REQUESTS, "
                 "explains its arguments.", r->name);
    else
        snprintf(text, sizeof(text),
                 "A request: rc.glsl and a module's settings file call it with #request, and -r evaluates it after "
                 "rc.glsl. Arguments are separated by spaces; strings may be quoted. glava(1), REQUESTS, has the "
                 "details.%s", strstr(r->desc, "deprecated") ? " It is deprecated, kept for old configurations." : "");
    put_para(d, text);
    size_t nv = 0;
    const char* vl[64];
    const struct value_row* rows[64];
    for (size_t t = 0; t < l->n && nv < 64; ++t)
        if (!strcmp(l->rows[t].owner, r->name)) { rows[nv] = &l->rows[t]; vl[nv] = l->rows[t].word; ++nv; }
    if (nv) {
        put_section(d, "Arguments");
        int col = table_col(d, vl, nv);
        for (size_t t = 0; t < nv; ++t)
            put_row(d, col, rows[t]->word, true, rows[t]->summary, NULL);
    }
    put_section(d, "Examples");
    size_t ne = 0;
    for (size_t t = 0; t < nv && ne < 3; ++t, ++ne)
        put_example(d, rows[t]->example, rows[t]->summary);
    for (size_t t = 0; t < ARRAY_LEN(request_samples) && !ne; ++t)
        if (!strcmp(request_samples[t].name, r->name)) {
            snprintf(line, sizeof(line), "glava -r '%s %s'", r->name, request_samples[t].value);
            put_example(d, line, request_samples[t].what);
            ++ne;
        }
    if (!ne && shader)
        put_example(d, "glava --check -m bars", "Compile the bars module, whose shaders use it");
    if (!ne || shader || ne == 1)
        put_example(d, "glava --list=requests", "Every request, with its arguments and values");
}

static void value_page(struct doc* d, const char* word, const struct value_list* l) {
    char buf[200], title[300], text[4096];
    snprintf(title, sizeof(title), "glava %s", word);
    put_title(d, title, shared_summary(l, word, buf, sizeof(buf)));
    const struct value_row* rows[64];
    size_t n = 0;
    bool requests = false;
    for (size_t t = 0; t < l->n && n < 64; ++t)
        if (!strcmp(l->rows[t].word, word)) {
            rows[n++] = &l->rows[t];
            requests |= l->rows[t].owner[0] != '-';
        }
    put_section(d, "Usage");
    size_t nreq = 0;
    for (size_t t = 0; t < n; ++t) {
        if (rows[t]->owner[0] == '-') {
            char line[400];
            if (!strcmp(rows[t]->owner, "--completion"))
                snprintf(line, sizeof(line), "glava completion %s", word);
            else
                snprintf(line, sizeof(line), "glava %s=%s", rows[t]->owner, word);
            put_usage(d, line);
        } else
            ++nreq;
    }
    if (nreq == 1 || (nreq > 1 && nreq <= 3)) {
        for (size_t t = 0; t < n; ++t)
            if (rows[t]->owner[0] != '-') {
                char line[400];
                snprintf(line, sizeof(line), "glava -r '%s %s'", rows[t]->owner, word);
                put_usage(d, line);
            }
    } else if (nreq > 3) {
        char line[400];
        snprintf(line, sizeof(line), "glava -r 'REQUEST %s'", word);
        put_usage(d, line);
    }
    put_section(d, "Description");
    size_t at = 0;
    if (n == 1)
        at += (size_t) snprintf(text, sizeof(text), "A value of %s%s: %s.", rows[0]->owner,
                                rows[0]->owner[0] == '-' ? "" : " (a request)", rows[0]->summary);
    else {
        at += (size_t) snprintf(text, sizeof(text), "What it means to each %s that takes it:",
                                requests ? "switch or request" : "switch");
        for (size_t t = 0; t < n && at < sizeof(text); ++t)
            at += (size_t) snprintf(text + at, sizeof(text) - at, "\n%s: %s", rows[t]->owner, rows[t]->summary);
    }
    put_para(d, text);
    put_section(d, "Examples");
    for (size_t t = 0; t < n && t < 3; ++t)
        put_example(d, rows[t]->example, rows[t]->summary);
    if (n == 1) {
        /* a second example: the page of the request that takes it, or the help that lists the switch */
        char line[400], what[400];
        if (rows[0]->owner[0] == '-') {
            snprintf(line, sizeof(line), "glava --help");
            snprintf(what, sizeof(what), "Every switch, %s among them", rows[0]->owner);
        } else {
            snprintf(line, sizeof(line), "glava help %s", rows[0]->owner);
            snprintf(what, sizeof(what), "The %s request and its other values", rows[0]->owner);
        }
        put_example(d, line, what);
    }
}

/* The modules whose settings file has `name` as a #define: each module with its value and comment */
struct define_hit {
    char module[256];
    char value[256];
    char comment[1024];
};

/* The settings file of the smoothing every spectrum module shares, listed as a module of this name */
#define SMOOTHING "smooth_parameters"

static size_t find_define(const char* name, const struct cli_paths* paths, struct define_hit* hits, size_t max) {
    static struct module_entry mods[MAX_MODULES];
    size_t mn = find_modules(paths, mods), n = 0;
    for (size_t t = 0; t <= mn && n < max; ++t) {
        const char* module = t < mn ? mods[t].name : SMOOTHING;
        char*  out = NULL;
        size_t sz  = 0;
        FILE*  mem = open_memstream(&out, &sz);
        if (!mem) continue;
        bool ok = list_defines(mem, module, paths);
        fclose(mem);
        if (ok && out) {
            for (char* line = out; line && *line; ) {
                char* end = strchr(line, '\n');
                if (end) *end = '\0';
                char* tab1 = strchr(line, '\t');
                char* tab2 = tab1 ? strchr(tab1 + 1, '\t') : NULL;
                if (tab1 && tab2 && (size_t) (tab1 - line) == strlen(name) && !strncmp(line, name, strlen(name))) {
                    snprintf(hits[n].module,  sizeof(hits[n].module),  "%.255s", module);
                    snprintf(hits[n].value,   sizeof(hits[n].value),   "%.*s", (int) (tab2 - tab1 - 1), tab1 + 1);
                    snprintf(hits[n].comment, sizeof(hits[n].comment), "%s", tab2 + 1);
                    ++n;
                    break;
                }
                line = end ? end + 1 : NULL;
            }
        }
        free(out);
    }
    return n;
}

/* A shell word for an example: quoted when it holds anything but letters, digits and -_.,#:/@% */
static const char* shell_word(const char* s, char* buf, size_t sz) {
    bool plain = *s != '\0';
    for (const char* p = s; *p && plain; ++p)
        plain = (*p >= 'a' && *p <= 'z') || (*p >= 'A' && *p <= 'Z') || (*p >= '0' && *p <= '9')
            || strchr("-_.,#:/@%=", *p);
    if (plain || strchr(s, '\'')) snprintf(buf, sz, "%s", s);
    else                          snprintf(buf, sz, "'%s'", s);
    return buf;
}

static void define_page(struct doc* d, const char* name, const struct define_hit* hits, size_t n) {
    char title[300], buf[600], line[1024], text[4096], word[700];
    snprintf(title, sizeof(title), "glava %s", name);
    bool smoothing = !strcmp(hits[0].module, SMOOTHING);
    const char* example = smoothing ? "bars" : hits[0].module;
    const char* comment = NULL;
    for (size_t t = 0; t < n && !comment; ++t)
        if (hits[t].comment[0]) comment = hits[t].comment;
    if (comment)
        summarize(comment, buf, sizeof(buf));
    else
        snprintf(buf, sizeof(buf), "A setting of the %s module", hits[0].module);
    put_title(d, title, buf);
    put_section(d, "Usage");
    for (size_t t = 0; t < n && t < 3 && !smoothing; ++t) {
        snprintf(line, sizeof(line), "glava -m %.255s -D %.255s=VALUE", hits[t].module, name);
        put_usage(d, line);
    }
    if (n > 3 || smoothing) {
        snprintf(line, sizeof(line), "glava -m MODULE -D %s=VALUE", name);
        put_usage(d, line);
    }
    snprintf(line, sizeof(line), "#define %s VALUE", name);
    put_usage(d, line);
    put_section(d, "Description");
    size_t at = 0;
    if (comment)
        at += (size_t) snprintf(text, sizeof(text), "%s%s\n\n", comment,
                                comment[strlen(comment) - 1] == '.' ? "" : ".");
    if (smoothing)
        snprintf(text + at, sizeof(text) - at,
                 "A setting of the smoothing that bars, graph, radial, circle and halo share: a #define in "
                 "smooth_parameters.glsl (%s there), which -D %s=VALUE overrides for one run (copy the file with "
                 "glava -C to change it for good).", hits[0].value, name);
    else {
        at += (size_t) snprintf(text + at, sizeof(text) - at,
                                "A module setting: a #define in MODULE.glsl, which -D %s=VALUE overrides for one run "
                                "(copy the file with glava -C to change it for good). In ", name);
        for (size_t t = 0; t < n && at < sizeof(text); ++t)
            at += (size_t) snprintf(text + at, sizeof(text) - at, "%s%s (%s)",
                                    t == 0 ? "" : (t + 1 == n ? " and " : ", "), hits[t].module, hits[t].value);
        if (at < sizeof(text)) snprintf(text + at, sizeof(text) - at, ".");
    }
    put_para(d, text);
    put_section(d, "Examples");
    snprintf(buf, sizeof(buf), "%s=%s", name, hits[0].value);
    snprintf(line, sizeof(line), "glava -m %s -D %s", example, shell_word(buf, word, sizeof(word)));
    snprintf(text, sizeof(text), "The %s module with %s at its default, %s", example, name, hits[0].value);
    put_example(d, line, text);
    snprintf(line, sizeof(line), "glava --list=defines -m %s", hits[0].module);
    snprintf(text, sizeof(text), "Every setting of %s, with its value and comment", hits[0].module);
    put_example(d, line, text);
}

/* An entry file (--list=entries) */
static bool entry_page(struct doc* d, const char* name, const struct cli_paths* paths) {
    char*  out = NULL;
    size_t sz  = 0;
    FILE*  mem = open_memstream(&out, &sz);
    if (!mem) return false;
    list_entries(mem, paths);
    fclose(mem);
    const char* origin = NULL;
    for (char* line = out; line && *line && !origin; ) {
        char* end = strchr(line, '\n');
        if (end) *end = '\0';
        char* tab = strchr(line, '\t');
        if (tab && (size_t) (tab - line) == strlen(name) && !strncmp(line, name, strlen(name)))
            origin = tab + 1;
        line = end ? end + 1 : NULL;
    }
    if (!origin) {
        free(out);
        return false;
    }
    char title[300], sum[200], line[600], text[1024];
    snprintf(title, sizeof(title), "glava %s", name);
    if (!strcmp(name, "rc.glsl"))
        snprintf(sum, sizeof(sum), "The main configuration, the entry file glava loads");
    else
        snprintf(sum, sizeof(sum), "An entry file in the %s shader directory", origin);
    put_title(d, title, sum);
    put_section(d, "Usage");
    snprintf(line, sizeof(line), "glava -e %s [switches]", name);
    put_usage(d, line);
    put_section(d, "Description");
    snprintf(text, sizeof(text),
             "An entry file: a configuration of its own, which picks a module with #request mod and sets up the "
             "window and the audio. glava loads rc.glsl unless -e names another; this one is in the %s shader "
             "directory.", origin);
    put_para(d, text);
    put_section(d, "Examples");
    snprintf(line, sizeof(line), "glava -e %s", name);
    snprintf(text, sizeof(text), "Run with %s as the configuration", name);
    put_example(d, line, text);
    put_example(d, "glava --list=entries", "The entry files -e can load");
    free(out);
    return true;
}

bool cli_print_topic(FILE* f, bool color, const char* topic, const char* audio_default,
                     const struct cli_paths* paths) {
    if (cli_print_command_help(f, color, topic)) return true;
    struct doc d;
    doc_init(&d, f, color);
    static struct module_entry mods[MAX_MODULES];
    size_t mn = find_modules(paths, mods);
    for (size_t t = 0; t < mn; ++t)
        if (!strcmp(mods[t].name, topic)) {
            module_page(&d, &mods[t], paths);
            return true;
        }
    struct value_list l = { 0 };
    each_value(&l, audio_default, paths);
    bool done = false;
    const struct cli_request* r = find_request(topic);
    if (r) {
        request_page(&d, r, &l);
        done = true;
    }
    for (size_t t = 0; t < l.n && !done; ++t)
        if (!strcmp(l.rows[t].word, topic)) {
            value_page(&d, topic, &l);
            done = true;
        }
    free(l.rows);
    if (done) return true;
    struct define_hit hits[16];
    size_t n = find_define(topic, paths, hits, ARRAY_LEN(hits));
    if (n) {
        define_page(&d, topic, hits, n);
        return true;
    }
    return entry_page(&d, topic, paths);
}

enum cli_list_result cli_list(FILE* f, const char* kind, const char* audio_default, const char* module,
                              const struct cli_paths* paths) {
    if (!strcmp(kind, "modules")) {
        struct module_entry mods[MAX_MODULES];
        size_t n = find_modules(paths, mods);
        for (size_t t = 0; t < n; ++t)
            fprintf(f, "%s\t%s\n", mods[t].name, mods[t].origin);
    } else if (!strcmp(kind, "requests")) {
        for (size_t t = 0; t < ARRAY_LEN(cli_requests); ++t) {
            const struct cli_request* r = &cli_requests[t];
            fprintf(f, "%s\t%s\t%s\t%s\n", r->name, r->args, r->choices ? r->choices : "", r->desc);
        }
    } else if (!strcmp(kind, "backends")) {
        const char* names[2], * def;
        size_t n = window_backends(names, &def);
        for (size_t t = 0; t < n; ++t)
            fprintf(f, "%s\t%s\n", names[t], def && !strcmp(def, names[t]) ? "default" : "");
    } else if (!strcmp(kind, "audio")) {
        const char* names[8];
        size_t n = audio_backends(names, 8, audio_default);
        for (size_t t = 0; t < n; ++t)
            fprintf(f, "%s\t%s\n", names[t], !strcmp(names[t], audio_default) ? "default" : "");
    } else if (!strcmp(kind, "types")) {
        for (size_t t = 0; bind_types[t].n != NULL; ++t)
            if (bind_types[t].i != STDIN_TYPE_NONE)
                fprintf(f, "%s\n", bind_types[t].n);
    } else if (!strcmp(kind, "entries")) {
        list_entries(f, paths);
    } else if (!strcmp(kind, "options")) {
        for (size_t t = 0; t < ARRAY_LEN(cli_options); ++t) {
            const struct cli_option* o = &cli_options[t];
            char s[3] = { '-', o->short_name, '\0' };
            fprintf(f, "--%s\t%s\t%s\t%s\n", o->long_name, o->short_name ? s : "",
                    o->arg ? (o->opt_arg ? "optional" : "required") : "none", o->desc);
        }
    } else if (!strcmp(kind, "monitors")) {
        /* the X display's monitors, left to right: NAME, WIDTHxHEIGHT+X+Y, primary */
        struct xwin_monitor m[32];
        int n = xwin_monitors(NULL, NULL, m, 32);
        for (int t = 0; t < n; ++t)
            fprintf(f, "%s\t%dx%d+%d+%d\t%s\n", m[t].name, m[t].w, m[t].h, m[t].x, m[t].y,
                    m[t].primary ? "primary" : "");
    } else if (!strcmp(kind, "defines")) {
        if (!list_defines(f, module ? module : "bars", paths)) {
            fprintf(stderr, "Error: no settings file %s.glsl in any shader directory (the module is chosen with -m)\n",
                    module ? module : "bars");
            return CLI_LIST_FAILED;
        }
    } else if (!strcmp(kind, "topics")) {
        list_topics(f, audio_default, paths);
    } else if (!strcmp(kind, "values")) {
        list_values(f, audio_default, paths);
    } else
        return CLI_LIST_UNKNOWN;
    return CLI_LIST_OK;
}

bool cli_completion(FILE* f, const char* shell) {
    const char* script = NULL;
    if      (!strcmp(shell, "zsh"))  script = completion_zsh;
    else if (!strcmp(shell, "bash")) script = completion_bash;
    else if (!strcmp(shell, "fish")) script = completion_fish;
    if (!script) return false;
    fputs(script, f);
    return true;
}

const char* cli_request_choices(const char* name) {
    for (size_t t = 0; t < ARRAY_LEN(cli_requests); ++t)
        if (!strcmp(cli_requests[t].name, name))
            return cli_requests[t].choices;
    return NULL;
}
