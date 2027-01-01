#!/usr/bin/env bash
# What glava-gallery (gallery.sh) says about itself: --help, the man page and the completions, all from the one spec
# below, so they agree. gallery.sh runs it; it reads no configuration and starts nothing.
#
#   gallery_help.sh help | manpage | completion zsh | completion bash
set -euo pipefail

# Lines are KIND<TAB>FIELDS: N name and summary; S a section; U usage; P a paragraph; T a table's term and
# description; E an example and what it does
spec() {
    cat <<'EOF'
N	glava-gallery	Browse GLava's example presets and color styles, and run them
S	Usage
U	glava-gallery
U	glava-gallery --demo [PRESET]
U	glava-gallery --list | --report | --check
U	glava-gallery --test [--all] [PRESET...] [switches]
U	glava-gallery --bench [--show] [PRESET...] [switches]
U	glava-gallery web [--port=N] [--open]
U	glava-gallery web --record [--all]
U	glava-gallery completion SHELL
U	glava-gallery manpage
S	Description
P	Without arguments: an fzf list of the presets, whose preview shows what each one demonstrates and its settings against the installed defaults. Enter runs the preset in a window of its own, or turns it off; f1 lists the other keys, and ? does in demo mode. ctrl-\ opens a menu of what can be done with a preset. The windows have a configuration directory of their own, so your rc.glsl and module settings are not read or changed.
P	The windows listen to the default output while it plays, else to one that does (that needs pactl); alt-a steps through the outputs that play and a generated signal.
P	web serves a page for a browser on this machine: a short clip of each preset in every style, and the presets with a control for each setting, which a glava window beside the browser follows as it moves. What you make there is saved as a preset of your own, or exported to backdrop.
P	It needs fzf 0.40 or later and python3. Demo mode, --test and the names over the windows also need GTK 3 for Python (python3-gi, python3-gi-cairo, gir1.2-gtk-3.0), and editing a preset needs rofi. The clips of web need Xvfb and ffmpeg.
S	Commands
T	web	Serve the gallery as a web page, to browse and change presets in
T	completion SHELL	Print the completion script for zsh or bash
T	manpage	Print the man page
S	Arguments
T	PRESET	A preset's name, the first column of --list
T	SHELL	zsh or bash
S	Switches
T	--demo	One preset after another, 20 seconds each, with keys in the window
T	--list	Print the presets: name, TAB, title
T	--report	Print what your ratings say, and what to try next
T	--check	Name the preset and style files that cannot be read (status 1)
T	--test	Run every preset, and every style with each module, and name those that do not work (status 1); with PRESET, those in every style
T	--all	With --test: every preset in every style; with web --record: the clips of every style too
T	--jobs=N	With --test: how many windows at a time (1 to 32; default: 6)
T	--keep=DIR	With --test: save a picture and the messages of each that fails
T	--bench	Measure what each preset costs, keep the numbers for the preview, and print them as a table
T	--runs=N	With --bench: how often each runs (1 to 99; default: 3)
T	--size=SIZE	With --bench: the windows' size, WIDTHxHEIGHT (default: 800x600)
T	--show	With --bench: print what was measured last, measuring nothing
T	--port=N	With web: the port on 127.0.0.1 (default: 8477)
T	--open	With web: open the page in the browser
T	--record	With web: record the clips that are missing, and end
T	-h, --help	Show this help
S	Environment
T	GLAVA	The glava to run
T	GLAVA_GALLERY_CONFIG	Your presets, styles and ratings (default: ~/.config/glava/gallery)
T	GLAVA_GALLERY_DIR	The shipped presets
T	GLAVA_GALLERY_STYLES	The shipped color styles
T	GLAVA_SHADERS	The installed shaders the preview compares with
T	GALLERY_DEMO_SECONDS	How long demo mode shows a preset (default: 20)
S	Files
T	~/.config/glava/gallery/	presets/NAME.preset, styles/NAME.style and ratings.tsv
T	~/.local/state/glava/gallery-bench.json	What --bench measured
T	~/.cache/glava/gallery/	The clips of web, and index.json, which names each preset's; one not used for a week is deleted
S	Examples
E	glava-gallery	Browse the presets
E	glava-gallery --demo bars-bass	Demo mode, starting with the preset bars-bass
E	glava-gallery --test bars-bass	Check bars-bass in every style
E	glava-gallery web --open	Browse and change presets in the browser
E	glava-gallery --bench --show	What each preset costs, as last measured
E	glava-gallery --report	The modules, styles and settings you rated best
S	See also
P	glava(1), glava --help
EOF
}

help() {
    local width=${FZF_PREVIEW_COLUMNS:-${COLUMNS:-}} color=0
    [[ $width =~ ^[1-9][0-9]*$ ]] || width=$( { [[ -t 1 ]] && tput cols; } 2>/dev/null || echo 80)
    (( width <= 100 )) || width=100
    (( width >= 40 )) || width=40
    if [[ -z ${NO_COLOR:-} && ( -t 1 || ${CLICOLOR_FORCE:-0} == 1 ) ]]; then color=1; fi
    spec | awk -F '\t' -v width="$width" -v color="$color" '
        function paint(code, s) { return color && s != "" ? "\033[" code "m" s "\033[0m" : s }
        # text from column `at` on, wrapped there; `used` is where the line stands now
        function wrap(text, at, used,   n, w, i) {
            n = split(text, w, " ")
            for (i = 1; i <= n; i++) {
                if (used > at && used + 1 + length(w[i]) > width) { printf "\n"; used = 0 }
                if (used < at) { printf "%*s", at - used, ""; used = at }
                else if (i > 1) { printf " "; used++ }
                printf "%s", w[i]; used += length(w[i])
            }
            printf "\n"
        }
        $1 == "N" { print paint("1", $2) " - " $3; next }
        $1 == "S" { print ""; print paint("1", $2 ":"); next }
        $1 == "U" { print "  " $2; next }
        $1 == "P" { wrap($2, 2, 0); next }
        $1 == "E" { print "  " paint("36", $2); wrap($3, 6, 0); next }
        $1 == "T" {
            printf "  %s", paint("36", $2)
            used = 2 + length($2)
            if (used > 25) { printf "\n"; used = 0 }
            wrap($3, 27, used)
        }'
}

manpage() {
    local version=$1
    spec | awk -F '\t' -v version="$version" '
        function esc(s) { gsub(/\\/, "\\e", s); gsub(/-/, "\\-", s); sub(/^[.\x27]/, "\\\\\\&&", s); return s }
        $1 == "N" { printf ".TH GLAVA\\-GALLERY 1 \"\" \"glava %s\" \"User Commands\"\n.SH NAME\n%s \\- %s\n", version, esc($2), esc($3); next }
        $1 == "S" { sec = $2; print ".SH " toupper(sec == "Usage" ? "Synopsis" : sec == "Switches" ? "Options" : sec); first = 1; next }
        $1 == "U" { if (!first) print ".br"; print esc($2); first = 0; next }
        $1 == "P" { if (!first) print ".PP"; print esc($2); first = 0; next }
        { print ".TP\n.B " esc($2) "\n" esc($3) }'
}

# switches: --NAME<TAB>description, of the Switches section, and commands: likewise
switches() { spec | awk -F '\t' '$1 == "S" { s = $2 } s == "Switches" && $1 == "T" { n = $2; sub(/^-., /, "", n); sub(/=[A-Z]+$/, "=", n); print n "\t" $3 }'; }
commands() { spec | awk -F '\t' '$1 == "S" { s = $2 } s == "Commands" && $1 == "T" { split($2, a, " "); print a[1] "\t" $3 }'; }

# shellcheck disable=SC2016 # it writes shell code
completion() {
    local name what q="'\\''"
    case $1 in
        zsh)
            echo '#compdef glava-gallery gallery.sh'
            echo '# written by `glava-gallery completion zsh`'
            echo 'local -a commands switches presets'
            echo 'commands=('
            while IFS=$'\t' read -r name what; do printf "  '%s:%s'\n" "$name" "${what//\'/$q}"; done < <(commands)
            echo ')'
            echo 'switches=('
            while IFS=$'\t' read -r name what; do printf "  '%s:%s'\n" "$name" "${what//\'/$q}"; done < <(switches)
            cat <<'EOF'
  '-h:Show this help'
)
if (( CURRENT == 2 )); then
  if [[ $PREFIX == -* ]]; then
    _describe -t options switch switches
  else
    _describe -t commands command commands
    _describe -t options switch switches
  fi
elif (( CURRENT == 3 )); then
  case $words[2] in
    (completion) _wanted shells expl shell compadd zsh bash ;;
    (--demo|--test|--bench)
      presets=(${${(f)"$($words[1] --list 2>/dev/null)"}//:/\\:})
      presets=(${presets/$'\t'/:})
      _describe -t presets preset presets ;;
  esac
fi
EOF
            ;;
        bash)
            echo '# bash completion for glava-gallery, written by `glava-gallery completion bash`'
            echo '_glava_gallery() {'
            echo '    local cur=${COMP_WORDS[COMP_CWORD]} words=() w'
            echo '    if (( COMP_CWORD == 1 )); then'
            printf '        words=(%s -h)\n' "$({ commands; switches; } | cut -f 1 | tr '\n' ' ' | sed 's/ $//')"
            cat <<'EOF'
    elif (( COMP_CWORD == 2 )); then
        case ${COMP_WORDS[1]} in
            completion) words=(zsh bash) ;;
            --demo|--test|--bench) mapfile -t words < <("${COMP_WORDS[0]}" --list 2>/dev/null | cut -f 1) ;;
        esac
    fi
    COMPREPLY=()
    for w in "${words[@]}"; do [[ $w != "$cur"* ]] || COMPREPLY+=("$w"); done
}
complete -F _glava_gallery glava-gallery
EOF
            ;;
        *) echo "glava-gallery: no completion for $1 (zsh, bash)" >&2; return 1 ;;
    esac
}

case ${1:-} in
    help)       help ;;
    manpage)    manpage "${2:-}" ;;
    completion) completion "${2:-}" ;;
    *)          echo "usage: gallery_help.sh help | manpage [VERSION] | completion SHELL" >&2; exit 2 ;;
esac
