#!/usr/bin/env bats
# glava --help, --color, --list and their error handling

load helpers

setup()    { glava_setup; }
teardown() { glava_teardown; }

ESC=$'\033'

@test "--help exits 0 and shows every section" {
    run "$GLAVA" --help
    [ "$status" -eq 0 ]
    [[ $output == "glava - "* ]]
    for section in Usage: Description: Commands: Switches: Environment: Files: Examples: "See also:"; do
        [[ $output == *"$section"* ]] || { echo "missing $section"; return 1; }
    done
}

@test "-h is the same as --help" {
    run "$GLAVA" -h
    [ "$status" -eq 0 ]
    local short=$output
    run "$GLAVA" --help
    [ "$output" = "$short" ]
}

@test "help is not colored when stdout is not a terminal" {
    run "$GLAVA" --help
    [[ $output != *"$ESC"* ]]
}

@test "--color=always colors help: bold headings, one accent for switches, dim placeholders" {
    local accent="${ESC}[38;2;85;187;221m"
    run "$GLAVA" --help --color=always
    [ "$status" -eq 0 ]
    [[ $output == "${ESC}[1mglava${ESC}[22m - "* ]]                                      # line 1
    [[ $output == *"${ESC}[1mUsage:${ESC}[22m"* ]]                                       # heading
    [[ $output == *"${accent}-h${ESC}[39m, ${accent}--help${ESC}[39m"* ]]                  # short, long
    [[ $output == *"${ESC}[2mREQUEST${ESC}[22m"* ]]                                      # placeholder
    [[ $output == *"${ESC}[2m(auto,${ESC}[22m"* ]]                                       # allowed values
}

@test "--color may come after --help" {
    run "$GLAVA" -h --color=always
    [[ $output == *"$ESC"* ]]
}

@test "FORCE_COLOR colors and NO_COLOR does not; --color wins over both" {
    FORCE_COLOR=1 run "$GLAVA" --help
    [[ $output == *"$ESC"* ]]
    FORCE_COLOR=1 run "$GLAVA" --help --color=never
    [[ $output != *"$ESC"* ]]
    NO_COLOR=1 run "$GLAVA" --help --color=always
    [[ $output == *"$ESC"* ]]
}

@test "NO_COLOR keeps a terminal uncolored" {
    command -v script >/dev/null || skip "script(1) not installed"
    run script -qec "NO_COLOR=1 $GLAVA --help" /dev/null
    [[ $output != *"$ESC"* ]]
    run script -qec "$GLAVA --help" /dev/null
    [[ $output == *"$ESC"* ]]
}

@test "--color rejects unknown values" {
    run "$GLAVA" --color=sometimes --help
    [ "$status" -eq 2 ]
    [[ $output == *'invalid --color value "sometimes"'* ]]
}

@test "plain help fits in 80 columns" {
    # HOME in the sandbox: the config line shows ~/..., as for a user, not the long temp path
    HOME=$SANDBOX run env -u COLUMNS -u FZF_PREVIEW_COLUMNS "$GLAVA" --help --color=never
    local long
    long=$(awk 'length > 80' <<< "$output")
    [ -z "$long" ] || { echo "$long"; return 1; }
}

@test "help documents every long option glava accepts" {
    local opts
    opts=$(sed -n '/static struct option p_opts/,/^};/p' "$SRCDIR/glava/glava.c" \
           | grep -oE '\{"[a-z-]+"' | tr -d '{"' | grep -v run-tests)
    run "$GLAVA" --help --color=never
    for o in $opts; do
        [[ $output == *"--$o"* ]] || { echo "--$o missing from help"; return 1; }
    done
}

@test "help lists this build's backends with their defaults" {
    FZF_PREVIEW_COLUMNS=100 run "$GLAVA" --help --color=never
    [[ $output == *"Audio input backend (pulseaudio, fifo; default: pulseaudio)"* ]] || { echo "$output"; return 1; }
}

@test "--list=options matches the getopt table" {
    local opts
    opts=$(sed -n '/static struct option p_opts/,/^};/p' "$SRCDIR/glava/glava.c" \
           | grep -oE '\{"[a-z-]+"' | tr -d '{"' | grep -v run-tests | sort)
    run bash -c "'$GLAVA' --list=options | cut -f1 | sed 's/^--//' | sort"
    [ "$output" = "$opts" ]
}

@test "--list=requests matches the request handlers in render.c" {
    local handlers
    handlers=$( { sed -n '/struct request_handler handlers\[\] = {/,/^    };/p' "$SRCDIR/glava/render.c" \
                    | grep -oE '\.name = "[a-z]+"' | cut -d'"' -f2
                  sed -n '/struct request_handler handlers\[\] = {/,/^    };/p' "$SRCDIR/glava/render.c" \
                    | grep -oE 'WINDOW_HINT\([a-z]+\)' | sed -E 's/WINDOW_HINT\((.*)\)/set\1/'
                } | sort)
    [ -n "$handlers" ]
    run bash -c "'$GLAVA' --list=requests | cut -f1 | sort"
    [ "$output" = "$handlers" ]
}

@test "--list=requests has four tab-separated fields per line" {
    run "$GLAVA" --list=requests
    [ "$status" -eq 0 ]
    local bad
    bad=$(awk -F'\t' 'NF != 4' <<< "$output")
    [ -z "$bad" ] || { echo "$bad"; return 1; }
}

@test "--list=modules finds the installed modules" {
    [ "$STANDALONE" = 1 ] || skip "system modules are only in a known place in standalone builds"
    run "$GLAVA" --list=modules
    [ "$status" -eq 0 ]
    for m in bars circle graph halo radial vu waterfall wave; do
        assert_line_in_output "$m	system"
    done
}

@test "--list=modules includes user modules, which shadow system ones" {
    make_user_module mymod
    make_user_module bars
    run "$GLAVA" --list=modules
    assert_line_in_output "mymod	user"
    if [ "$STANDALONE" = 1 ]; then
        assert_line_in_output "bars	user"
        [[ $output != *"bars	system"* ]]
    fi
}

@test "--list=modules ignores directories without 1.frag" {
    mkdir -p "$USERDIR/notamodule"
    touch "$USERDIR/notamodule/2.frag"
    run "$GLAVA" --list=modules
    [[ $output != *notamodule* ]]
}

@test "--list=modules is sorted and unique" {
    make_user_module zzz
    make_user_module aaa
    run bash -c "'$GLAVA' --list=modules | cut -f1"
    [ "$output" = "$(sort -u <<< "$output")" ]
}

@test "--list=entries lists only files that select a module" {
    [ "$STANDALONE" = 1 ] || skip "system entries are only in a known place in standalone builds"
    printf '#request mod bars\n' > "$USERDIR/mine.glsl"
    printf '#define X 1\n' > "$USERDIR/params.glsl"
    run "$GLAVA" --list=entries
    assert_line_in_output "rc.glsl	system"
    assert_line_in_output "mine.glsl	user"
    [[ $output != *params.glsl* ]]
    [[ $output != *smooth_parameters* ]]
    [[ $output != *env_* ]]
    [[ $output != *bars.glsl* ]]
}

@test "--list=backends and --list=audio mark one default each" {
    run bash -c "'$GLAVA' --list=audio | grep -c 'default\$'"
    [ "$output" = 1 ]
    DISPLAY=:0 run bash -c "'$GLAVA' --list=backends | grep -c 'default\$'"
    [ "$output" = 1 ]
}

@test "--list=types gives the GLSL types --pipe accepts" {
    run "$GLAVA" --list=types
    [ "$output" = "$(printf 'int\nfloat\nbool\nvec2\nvec3\nvec4')" ]
}

@test "--pipe refuses binding names OpenGL would reserve: a leading '_' or a '__'" {
    local name
    for name in _x 'a__b'; do
        run "$GLAVA" --pipe="$name" --check
        [ "$status" -eq 2 ] && [[ $output == *"invalid pipe binding name: \"$name\""* ]] \
            && [[ $output == *"OpenGL reserves names with"* ]] || { echo "$name: $status: $output"; return 1; }
    done
}

@test "--list rejects unknown kinds and names the valid ones" {
    run "$GLAVA" --list=shaders
    [ "$status" -eq 2 ]
    [[ $output == *'unknown --list kind "shaders" (modules, requests, backends, audio, types, entries, options, defines, monitors, topics, values)'* ]]
}

@test "unknown options fail" {
    run "$GLAVA" --no-such-option
    [ "$status" -eq 2 ]
}

@test "--version prints the version" {
    run "$GLAVA" --version
    [ "$status" -eq 0 ]
    [[ $output == "GLava (glava) v"* ]]
}

@test "--version is the source tree's version now, not when the build was configured" {
    [[ -e $SRCDIR/.git ]] || skip "needs a git checkout of glava"
    run "$GLAVA" --version
    [[ $output == "GLava (glava) $("$SRCDIR/tools/version.sh") ("* ]] || { echo "$output, want $("$SRCDIR/tools/version.sh")"; return 1; }
}

@test "--version names the release type of the build" {
    # --run-tests exists only in debug builds (GLAVA_DEBUG); a release build rejects it
    if "$GLAVA" --run-tests --version >/dev/null 2>&1; then want="(debug, "; else want="(stable, "; fi
    run "$GLAVA" --version
    [[ $output == *"$want"* ]] || { echo "want $want in: $output"; return 1; }
}

@test "--copy-config links every module directory to one that exists" {
    run "$GLAVA" --copy-config
    [ "$status" -eq 0 ]
    local n=0 link
    for link in "$USERDIR"/*; do
        [[ -L $link ]] || continue
        n=$((n + 1))
        [[ -d $link/ ]] || { echo "broken: $link -> $(readlink "$link")"; return 1; }
    done
    [ "$n" -ge 5 ]
    [ -d "$USERDIR/util/" ]
    [ -f "$USERDIR/rc.glsl" ]
}

@test "--source rejects a double quote" {
    run "$GLAVA" --source 'bad"name'
    [ "$status" -ne 0 ]
    [[ $output == *"--source cannot contain"* ]]
}

@test "help documents -s/--source" {
    run "$GLAVA" --help --color=never
    [[ $output == *"-s, --source=SOURCE"* ]]
}

@test "--copy-config skips the WM presets, which are only read from the system directory" {
    run "$GLAVA" --copy-config
    [ "$status" -eq 0 ]
    [ -f "$USERDIR/rc.glsl" ]
    [ -f "$USERDIR/env_default.glsl" ]
    ! ls "$USERDIR"/env_*.glsl | grep -v '/env_default\.glsl$' || return 1
}

@test "--config-dir replaces the user configuration directory for --list and --copy-config" {
    local dir=$SANDBOX/elsewhere
    mkdir -p "$dir/dirmod"
    printf 'void main() {}\n' > "$dir/dirmod/1.frag"
    run "$GLAVA" --config-dir="$dir" --list=modules
    assert_line_in_output "dirmod	user"
    run "$GLAVA" --list=modules
    [[ $output != *dirmod* ]]
    run "$GLAVA" --config-dir "$dir" --copy-config
    [ "$status" -eq 0 ]
    [ -f "$dir/rc.glsl" ]
    [ ! -e "$USERDIR/rc.glsl" ]
}

# make_xdg_module DIR NAME: a module NAME in $SANDBOX/DIR/glava
make_xdg_module() {
    mkdir -p "$SANDBOX/$1/glava/$2"
    printf 'out vec4 fragment;\nvoid main() { fragment = vec4(1.0); }\n' > "$SANDBOX/$1/glava/$2/1.frag"
}

@test "XDG_CONFIG_DIRS: --list shows the modules of entries with an rc.glsl (upstream #140)" {
    [ "$STANDALONE" = 0 ] || skip "standalone builds only search the source tree"
    make_xdg_module xdg1 onemod
    echo '#request mod onemod' > "$SANDBOX/xdg1/glava/rc.glsl"
    make_xdg_module xdg2 twomod  # no rc.glsl: never the entry directory, so never loaded from
    XDG_CONFIG_DIRS="relative/dir:$SANDBOX/missing:$SANDBOX/xdg2:$SANDBOX/xdg1" run "$GLAVA" --list=modules
    [ "$status" -eq 0 ]
    assert_line_in_output "onemod	system"
    assert_line_in_output "bars	system"
    [[ $output != *twomod* ]]
}

@test "XDG_CONFIG_DIRS: --copy-config copies the first entry with an rc.glsl, before the install path" {
    [ "$STANDALONE" = 0 ] || skip "standalone builds only search the source tree"
    mkdir -p "$SANDBOX/xdg1/glava" "$SANDBOX/xdg2/glava"
    echo '// from xdg1' > "$SANDBOX/xdg1/glava/rc.glsl"
    echo '// from xdg2' > "$SANDBOX/xdg2/glava/rc.glsl"
    XDG_CONFIG_DIRS="$SANDBOX/nothing:$SANDBOX/xdg1:$SANDBOX/xdg2" run "$GLAVA" --copy-config
    [ "$status" -eq 0 ] && grep -q 'from xdg1' "$USERDIR/rc.glsl"
}

@test "XDG_CONFIG_HOME empty or relative is ignored, and a missing HOME comes from the user database" {
    [ "$STANDALONE" = 0 ] || skip "standalone builds use the source tree's userconf"
    local pwhome
    pwhome=$(getent passwd "$(id -u)" | cut -d: -f6)
    # help shows the user directory in its Files section, $HOME as ~
    XDG_CONFIG_HOME= HOME=$SANDBOX/h run "$GLAVA" -h
    [[ $output == *"  ~/.config/glava/rc.glsl  "* ]] || { echo "empty: $output"; return 1; }
    XDG_CONFIG_HOME=rel/conf HOME=$SANDBOX/h run "$GLAVA" -h
    [[ $output == *"  ~/.config/glava/rc.glsl  "* ]] || { echo "relative: $output"; return 1; }
    XDG_CONFIG_HOME=$SANDBOX/x HOME=$SANDBOX/h run "$GLAVA" -h
    [[ $output == *"  $SANDBOX/x/glava/rc.glsl"* ]] || { echo "absolute: $output"; return 1; }
    run env -u HOME -u XDG_CONFIG_HOME "$GLAVA" -h
    [[ $output == *"  $pwhome/.config/glava/rc.glsl"* ]] || { echo "no HOME (expected $pwhome): $output"; return 1; }
}

@test "XDG_CONFIG_DIRS: an entry with an rc.glsl loads its module; the stock util/ still comes from the install path" {
    # an installed build (tools/ci.sh install): standalone builds only search the source tree
    [ "$STANDALONE" = 0 ] || skip "standalone builds only search the source tree"
    command -v xvfb-run >/dev/null || skip "needs xvfb-run (--check compiles shaders on a display)"
    mkfifo "$SANDBOX/audio.fifo"
    local audio=(-a fifo -r "setsource $SANDBOX/audio.fifo")
    local xdg=$SANDBOX/xdg1/glava
    mkdir -p "$xdg/xdgmod"
    echo '#request mod xdgmod' > "$xdg/rc.glsl"
    printf 'out vec4 fragColor;\nvoid main() { fragColor = vec4(1.0); }\n' > "$xdg/xdgmod/1.frag"
    XDG_CONFIG_DIRS=$SANDBOX/xdg1 run xvfb-run -a timeout 30 "$GLAVA" "${audio[@]}" --check -v
    [ "$status" -eq 0 ] && [[ $output == *"check: ok"* ]] || { echo "xdg entry: $status: $output"; return 1; }
    # a glava/ directory without rc.glsl is not the entry directory and changes nothing
    rm "$xdg/rc.glsl"
    XDG_CONFIG_DIRS=$SANDBOX/xdg1 run xvfb-run -a timeout 30 "$GLAVA" "${audio[@]}" --check -m bars
    [ "$status" -eq 0 ] || { echo "no rc.glsl: $status: $output"; return 1; }
}

@test "--copy-config creates missing parent directories (a new account without ~/.config)" {
    run "$GLAVA" --config-dir "$SANDBOX/a/b/c" --copy-config
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ -f "$SANDBOX/a/b/c/rc.glsl" ]
    [ -f "$SANDBOX/a/b/c/env_default.glsl" ]
    # relative, with a trailing slash
    run "$GLAVA" --config-dir "x/y/" --copy-config
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ -f "x/y/rc.glsl" ]
    # a parent that is a file is an error, not a crash
    touch "$SANDBOX/file"
    run "$GLAVA" --config-dir "$SANDBOX/file/sub" --copy-config
    [ "$status" -eq 1 ] && [[ $output == *"could not create directory"*"Not a directory"* ]] || { echo "$status: $output"; return 1; }
}

@test "an empty --config-dir is an error, not the root directory" {
    run "$GLAVA" --config-dir= --list=modules
    [ "$status" -eq 2 ] && [[ $output == *"--config-dir needs a directory"* ]] || { echo "$status: $output"; return 1; }
    run "$GLAVA" --config-dir "" --copy-config
    [ "$status" -eq 2 ] && [[ $output == *"--config-dir needs a directory"* ]] || { echo "$status: $output"; return 1; }
}

@test "no X server: an error and exit 1, not an abort with a core dump" {
    DISPLAY=:9876 run "$GLAVA" -a fifo -s "$SANDBOX/none.fifo" --check
    [ "$status" -eq 1 ] && [[ $output == *"XOpenDisplay(): could not establish connection"* ]] \
        || { echo "$status: $output"; return 1; }
}

@test "--copy-config honors the umask and copies files without the execute bit" {
    run bash -c "umask 077 && '$GLAVA' --config-dir '$SANDBOX/c077' --copy-config"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(stat -c %a "$SANDBOX/c077")" = 700 ] && [ "$(stat -c %a "$SANDBOX/c077/rc.glsl")" = 600 ] \
        || { stat -c '%a %n' "$SANDBOX/c077" "$SANDBOX/c077/rc.glsl"; return 1; }
    run bash -c "umask 022 && '$GLAVA' --config-dir '$SANDBOX/c022' --copy-config"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(stat -c %a "$SANDBOX/c022/rc.glsl")" = 644 ] || { stat -c '%a %n' "$SANDBOX/c022/rc.glsl"; return 1; }
}

@test "--copy-config copies through a shader directory of links and replaces a stale module link" {
    [ "$STANDALONE" = 1 ] || skip "copies from the source tree's shaders (standalone builds)"
    # standalone builds copy ../shaders/glava, relative to the working directory: make it all links (stow, Nix)
    mkdir -p "$SANDBOX/tree/run" "$SANDBOX/tree/shaders/glava" "$SANDBOX/dest/radial"
    local f
    for f in "$SRCDIR"/shaders/glava/*; do ln -s "$f" "$SANDBOX/tree/shaders/glava/"; done
    ln -s /nonexistent/bars "$SANDBOX/dest/bars"   # left by an older install
    cd "$SANDBOX/tree/run"
    run "$GLAVA" -v --config-dir "$SANDBOX/dest" --copy-config
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ -f "$SANDBOX/dest/rc.glsl" ] && [ ! -L "$SANDBOX/dest/rc.glsl" ] || { ls -l "$SANDBOX/dest"; return 1; }
    [ -f "$SANDBOX/dest/bars/1.frag" ] || { echo "bars still dangles: $(readlink "$SANDBOX/dest/bars")"; return 1; }
    [[ $output == *"(was '/nonexistent/bars')"* ]] || { echo "$output"; return 1; }
    # a directory of the user's own is kept
    [ -d "$SANDBOX/dest/radial" ] && [ ! -L "$SANDBOX/dest/radial" ] || { ls -l "$SANDBOX/dest"; return 1; }
    # a second copy leaves the links as they are, quietly
    run "$GLAVA" -v --config-dir "$SANDBOX/dest" --copy-config
    [ "$status" -eq 0 ] && [[ $output != *symlink* ]] || { echo "$output"; return 1; }
}

@test "--copy-config never empties the installed files: a user directory or file that links to them" {
    [ "$STANDALONE" = 1 ] || skip "copies from the source tree's shaders (standalone builds)"
    # an installed tree of its own: the bug emptied the files it copied from
    mkdir -p "$SANDBOX/tree/run" "$SANDBOX/tree/shaders" "$SANDBOX/user"
    cp -r "$SRCDIR/shaders/glava" "$SANDBOX/tree/shaders/glava"
    chmod -R u+w "$SANDBOX/tree/shaders"
    ln -s "$SANDBOX/tree/shaders/glava" "$SANDBOX/linked"
    cd "$SANDBOX/tree/run"
    run "$GLAVA" --config-dir "$SANDBOX/linked" --copy-config
    [ "$status" -ne 0 ] || { echo "exit 0: $output"; return 1; }
    [[ $output == *"is the installed configuration itself"* ]] || { echo "$output"; return 1; }
    diff -r "$SRCDIR/shaders/glava" "$SANDBOX/tree/shaders/glava"
    # one file linked: it stays a link, and the others are copied
    ln -s "$SANDBOX/tree/shaders/glava/rc.glsl" "$SANDBOX/user/rc.glsl"
    run "$GLAVA" -v --config-dir "$SANDBOX/user" --copy-config
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ -L "$SANDBOX/user/rc.glsl" ]
    [ -s "$SANDBOX/user/bars.glsl" ]
    diff -r "$SRCDIR/shaders/glava" "$SANDBOX/tree/shaders/glava"
}

@test "--copy-config fails when a file cannot be written, and refuses --check" {
    [ "$(id -u)" -ne 0 ] || skip "root writes anywhere"
    mkdir "$SANDBOX/ro"
    chmod 555 "$SANDBOX/ro"
    run "$GLAVA" --config-dir "$SANDBOX/ro" --copy-config
    chmod 755 "$SANDBOX/ro"
    [ "$status" -eq 1 ] || { echo "status $status: $output"; return 1; }
    [[ $output == *"failed to open (destination)"* ]] || { echo "$output"; return 1; }
    run "$GLAVA" --config-dir "$SANDBOX/new" --check --copy-config
    [ "$status" -eq 2 ] || { echo "status $status: $output"; return 1; }
    [ ! -e "$SANDBOX/new" ]
}

@test "commands that print fail when the output cannot be written (a full disk)" {
    [ -c /dev/full ] || skip "needs /dev/full"
    local args
    for args in --version --help --list=modules --completion=zsh "help bars" "completion bash" "help completion"; do
        # shellcheck disable=SC2086 # words
        run bash -c '"$0" "$@" > /dev/full' "$GLAVA" $args
        [ "$status" -eq 1 ] || { echo "$args: status $status: $output"; return 1; }
        [[ $output == *"standard output failed"* ]] || { echo "$args: $output"; return 1; }
    done
}

@test "a positional argument is an error, with a hint for a detached --pipe value or a module name" {
    run "$GLAVA" radial
    [ "$status" -eq 2 ] && [[ $output == *"Unexpected argument 'radial': a module is chosen with -m radial"* ]] \
        || { echo "$status: $output"; return 1; }
    run "$GLAVA" --pipe fg
    [ "$status" -eq 2 ] && [[ $output == *"attached to the option (--pipe=fg or -pfg)"* ]] || { echo "$status: $output"; return 1; }
    run "$GLAVA" --check -- -x
    [ "$status" -eq 2 ] && [[ $output == *"Unexpected argument '-x'"* ]] || { echo "$status: $output"; return 1; }
}

@test "request numbers parse whole: 12abc and out-of-range integers are errors; hex and 1e-2 still work" {
    # requests run before the window, but after a backend is picked, which needs a display
    local -a disp=()
    if [[ -z ${DISPLAY:-} ]]; then
        command -v xvfb-run >/dev/null || skip "needs a display or xvfb-run"
        disp=(xvfb-run -a)
    fi
    # ending with an unknown request exits right after the others
    run "${disp[@]}" "$GLAVA" -r 'setbufsize 12abc' -r nosuchrequest
    [ "$status" -eq 2 ] && [[ $output == *"request 'setbufsize' expects an integer, got '12abc'"* ]] \
        || { echo "$status: $output"; return 1; }
    run "${disp[@]}" "$GLAVA" -r 'setsmoothfactor 0.5x' -r nosuchrequest
    [[ $output == *"request 'setsmoothfactor' expects a number, got '0.5x'"* ]] || { echo "$output"; return 1; }
    run "${disp[@]}" "$GLAVA" -r 'setframerate 99999999999' -r nosuchrequest
    [[ $output == *"expects an integer, got '99999999999'"* ]] || { echo "$output"; return 1; }
    run "${disp[@]}" "$GLAVA" -r 'setframerate 0x3c' -r 'setsmoothfactor 1e-2' -r nosuchrequest
    [[ $output == *"unknown request type 'nosuchrequest'"* && $output != *expects* ]] || { echo "$output"; return 1; }
}

@test "the modules' 8-neighbour smoothing reads 8 different neighbours" {
    run python3 -I - "$SRCDIR/shaders/glava" <<'PY'
import glob, re, sys
bad = []
for path in sorted(glob.glob(sys.argv[1] + "/*/*.frag")):
    offs = re.findall(r"a\d = texelFetch\(tex, ivec2\(\(gl_FragCoord\.x ([+-] \d)\), \(gl_FragCoord\.y ([+-] \d)\)\)",
                      open(path).read())
    norm = [(int(x.replace(" ", "")), int(y.replace(" ", ""))) for x, y in offs]
    if offs and len(set(norm)) != len(norm):
        bad.append(f"{path}: {norm}")
print("\n".join(bad) if bad else "ok")
PY
    [ "$output" = ok ] || { echo "$output"; return 1; }
}

@test "exit status 2 means a configuration error (running again fails the same way), 1 another failure" {
    run "$GLAVA" --no-such-option
    [ "$status" -eq 2 ] || { echo "option: $status: $output"; return 1; }
    run "$GLAVA" stray-operand
    [ "$status" -eq 2 ] || { echo "operand: $status: $output"; return 1; }
    # no display is no configuration error: it may be there next time
    run env -u DISPLAY "$GLAVA" -r nosuchrequest
    [ "$status" -eq 1 ] && [[ $output == *"No backend available"* || $output == *"XOpenDisplay"* ]] \
        || { echo "no display: $status: $output"; return 1; }
    local -a disp=()
    if [[ -z ${DISPLAY:-} ]]; then
        command -v xvfb-run >/dev/null || skip "needs a display or xvfb-run"
        disp=(xvfb-run -a)
    fi
    run "${disp[@]}" "$GLAVA" -r 'setframerate sixty' -r nosuchrequest
    [ "$status" -eq 2 ] || { echo "request: $status: $output"; return 1; }
}

@test "--list=defines lists the settings of -m's module: name, value and the comment above" {
    make_user_settings mymod
    run "$GLAVA" --list=defines -m mymod
    [ "$status" -eq 0 ] || { echo "$status: $output"; return 1; }
    local want
    want=$(printf '%s\t%s\t%s\n' \
        WIDTH 'PX(5)' 'Bar width in pixels' \
        GAP 1 'Bar width in pixels' \
        COLOR '@fg:mix(#3366b2, #a0a0b2, 0.5)' 'the color' \
        PLAIN 0 '' \
        HIDDEN_BY_IF 1 '')
    [ "$output" = "$want" ] || { diff <(echo "$want") <(echo "$output"); return 1; }
    run "$GLAVA" --list=defines -m nosuchmodule
    [ "$status" -eq 2 ] && [[ $output == *"no settings file nosuchmodule.glsl"* ]] || { echo "$status: $output"; return 1; }
}

@test "setprintframes is off by default in rc.glsl and the renderer" {
    grep -qx '#request setprintframes false' "$SRCDIR/shaders/glava/rc.glsl"
    grep -q '\.print_fps *= false,' "$SRCDIR/glava/render.c"
}

@test "--status-fd needs an open descriptor number: anything else is an error (exit 2)" {
    local arg
    for arg in 99 -1 x 7x ''; do
        run "$GLAVA" --status-fd="$arg" --check
        [ "$status" -eq 2 ] && [[ $output == *"--status-fd=$arg: not a file descriptor open for writing"* ]] \
            || { echo "--status-fd=$arg: $status: $output"; return 1; }
    done
    # an open one is taken: --help still prints and exits 0, and the exit event comes on the descriptor
    run "$GLAVA" --status-fd=7 -h 7> "$SANDBOX/status.jsonl"
    [ "$status" -eq 0 ] || { echo "$status: $output"; return 1; }
    [ "$(cat "$SANDBOX/status.jsonl")" = '{"event":"exit","status":0}' ] || { cat "$SANDBOX/status.jsonl"; return 1; }
}

@test "meson.build runs every bats suite but asan.bats (which needs an ASan build)" {
    local f name missing=()
    for f in "$SRCDIR"/tests/*.bats; do
        name=$(basename "$f" .bats)
        [ "$name" = asan ] && continue
        grep -E "^ *foreach suite : \[" "$SRCDIR/meson.build" | grep -q "'$name'" || missing+=("$name")
    done
    (( ${#missing[@]} == 0 )) || { echo "not in meson.build: ${missing[*]}"; return 1; }
}

# check_settings DIR MODULE...: each module's settings (--list=defines) have a comment, and each appears in its
# shaders (DIR/MODULE/*) or the shared util/ files they include; prints "MODULE NAME: why" for each that does not
check_settings() {
    python3 -I - "$GLAVA" "$@" <<'PY'
import glob, re, subprocess, sys
glava, root, mods = sys.argv[1], sys.argv[2], sys.argv[3:]
util = "".join(open(f).read() for f in glob.glob(root + "/util/*"))
for m in mods:
    out = subprocess.run([glava, "--list=defines", "-m", m], capture_output=True, text=True).stdout
    code = "".join(open(f).read() for f in glob.glob("%s/%s/*" % (root, m)))
    for line in out.splitlines():
        name, _, comment = line.split("\t")
        if not comment.strip():
            print("%s %s: no comment in %s.glsl" % (m, name, m))
        word = re.compile(r"\b%s\b" % re.escape(name))
        if not word.search(code) and not word.search(util):
            print("%s %s: no shader of the module reads it" % (m, name))
PY
}

@test "every setting of the shipped modules has a comment and is read by the module's shaders" {
    [ "$STANDALONE" = 1 ] || skip "the system modules are only in a known place in standalone builds"
    local mods
    mods=$("$GLAVA" --list=modules | cut -f1 | grep -vx test | sort -u)
    [ -n "$mods" ]
    run check_settings "$SRCDIR/shaders/glava" $mods
    [ "$status" -eq 0 ] && [ -z "$output" ] || { echo "$output"; return 1; }
    # the check itself: a setting with no comment, and one nothing reads, are both named
    make_user_module mine
    printf '/* read */\n#define USED 1\n\n#define BARE 2\n/* never read */\n#define IDLE 3\n' > "$USERDIR/mine.glsl"
    printf 'out vec4 fragment;\nvoid main() { fragment = vec4(float(USED + BARE)); }\n' > "$USERDIR/mine/1.frag"
    run check_settings "$USERDIR" mine
    assert_line_in_output "mine BARE: no comment in mine.glsl"
    assert_line_in_output "mine IDLE: no shader of the module reads it"
    [ "$(wc -l <<< "$output")" -eq 2 ] || { echo "$output"; return 1; }
}

@test "--copy-config keeps edited files as NAME.bak, .bak.1, ... and leaves unchanged ones alone" {
    local dir=$SANDBOX/again
    "$GLAVA" --config-dir "$dir" --copy-config
    run "$GLAVA" --config-dir "$dir" --copy-config
    [ "$status" -eq 0 ]
    [ -z "$output" ] || { echo "$output"; return 1; }
    run find "$dir" -name '*.bak*'
    [ -z "$output" ] || { echo "$output"; return 1; }
    echo '// first' >> "$dir/rc.glsl"
    run "$GLAVA" --config-dir "$dir" --copy-config
    [ "$status" -eq 0 ]
    [[ $output == *"rc.glsl' was changed: kept as "*"rc.glsl.bak'"* ]] || { echo "$output"; return 1; }
    echo '// second' >> "$dir/rc.glsl"
    "$GLAVA" --config-dir "$dir" --copy-config
    [ "$(tail -n 1 "$dir/rc.glsl.bak")" = '// first' ]
    [ "$(tail -n 1 "$dir/rc.glsl.bak.1")" = '// second' ]
    cmp "$dir/rc.glsl" "$SRCDIR/shaders/glava/rc.glsl"
}
