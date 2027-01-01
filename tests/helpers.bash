# Shared setup for the bats suites.
# shellcheck shell=bash disable=SC2034,SC2154  # STANDALONE/USERDIR/output are shared with bats
#
# GLAVA must name the built glava binary (meson test sets it); SRCDIR the
# source root. Each test gets a sandbox:
#   $SANDBOX/run           working directory
#   $SANDBOX/shaders/glava system shaders for standalone builds (../shaders/glava)
#   $SANDBOX/run/userconf  user shaders for standalone builds
#   $SANDBOX/config/glava  user shaders for installed builds ($XDG_CONFIG_HOME)
#   $SANDBOX/bin/glava     symlink, so completion scripts can run `glava`

: "${SRCDIR:=$(cd "$BATS_TEST_DIRNAME/.." && pwd)}"

# GLAVA_TEST_TOOLS_REQUIRED=1 (tools/ci.sh sets it): a skip because a tool is missing ("needs xwd", "fish not
# installed") fails the test instead, so a dependency CI lost does not turn its tests into silent skips. Skips for the
# display mode, the kind of build or a running PipeWire stay skips, and so does a reason ending in "(optional)": a
# tool CI does not install on purpose (KWin, which brings much of KDE).
if [[ ${GLAVA_TEST_TOOLS_REQUIRED:-} == 1 ]] && declare -F skip >/dev/null && ! declare -F bats_skip_tool >/dev/null; then
    eval "bats_skip_tool$(declare -f skip | sed '1s/^skip//')"
    skip() {
        local why=${1:-}
        if [[ $why =~ (^needs\ |\ not\ installed$|\ does\ not\ build) && ! $why =~ ^needs\ (its\ own|a\ standalone|a\ running) && ! $why =~ \(optional\)$ ]]; then
            echo "GLAVA_TEST_TOOLS_REQUIRED: would skip: $why" >&2
            return 1
        fi
        bats_skip_tool "$@"
    }
fi

# xvfb-run without bats's TAP stream: every process a test starts inherits file descriptor 3, and bats waits
# until the last holder closes it, so an Xvfb orphaned by a timeout (xvfb-run killed before its cleanup) held
# the whole suite until meson killed it at 900 s. timeout(1) runs the real xvfb-run, not this: close fd 3 there too.
xvfb-run() {
    local rc=0
    command xvfb-run "$@" 3>&- || rc=$?
    xvfb_reap
    return $rc
}

# xvfb_reap: wait (up to 15 s) for the X servers this test's xvfb-runs started to exit. xvfb-run TERMs its Xvfb
# and returns without waiting, and on a loaded runner (CI's ASan jobs) the server can outlive glava_teardown's grace.
# One still there after that was never told to exit (its xvfb-run killed first): it is stopped, with a note
xvfb_reap() {
    local p xs
    for _ in $(seq 150); do
        xs=
        for p in $(pgrep -u "$(id -u)" -x Xvfb); do
            tr '\0' '\n' 2>/dev/null < "/proc/$p/environ" | grep -qxF "XDG_CONFIG_HOME=$SANDBOX/config" && xs+=" $p"
        done
        [ -z "$xs" ] && return 0
        sleep 0.1
    done
    # still there after 15 s, idle: its xvfb-run was killed before its cleanup (seen in CI under ASan, the server
    # in ep_poll). Not glava's: stop it, and say so
    for p in $xs; do
        echo "xvfb_reap: stopping Xvfb $p, left by an xvfb-run that did not clean up ($(ps -o stat=,wchan= -p "$p" 2>/dev/null))" >&2
        kill -TERM "$p" 2>/dev/null
    done
    sleep 1
    for p in $xs; do kill -KILL "$p" 2>/dev/null; done
    return 0
}

# GLAVA_TEST_PROGRESS=FILE: each test appends a timestamped start and end line to FILE. meson keeps none of a
# suite's output when it kills the suite at its time limit, so this is what shows which test was running
# (tools/ci.sh prints its last lines when a run fails).
test_progress() {
    [[ -n ${GLAVA_TEST_PROGRESS:-} ]] || return 0
    printf '%(%T)T %s %s #%s: %s\n' -1 "$1" "${BATS_TEST_FILENAME##*/}" "${BATS_TEST_NUMBER:-?}" \
        "${BATS_TEST_DESCRIPTION:-}" >> "$GLAVA_TEST_PROGRESS" 2>/dev/null || true
}

glava_setup() {
    test_progress start
    [[ -n ${GLAVA:-} && -x $GLAVA ]] || {
        echo "GLAVA must point to the built glava binary" >&2
        return 1
    }
    SANDBOX=$(mktemp -d "${BATS_TEST_TMPDIR:-${TMPDIR:-/tmp}}/glava.XXXXXX")
    mkdir -p "$SANDBOX/run" "$SANDBOX/shaders" "$SANDBOX/bin" "$SANDBOX/config/glava"
    ln -s "$SRCDIR/shaders/glava" "$SANDBOX/shaders/glava"
    ln -s "$GLAVA" "$SANDBOX/bin/glava"
    # xvfb-run with a display no parallel run can take (tests/bin/xvfb-run: Xvfb -displayfd), where Xvfb is installed;
    # the real one's -a races for a display number when suites run at once
    if command -v Xvfb >/dev/null && command -v xauth >/dev/null; then
        ln -s "$SRCDIR/tests/bin/xvfb-run" "$SANDBOX/bin/xvfb-run"
    fi
    export XDG_CONFIG_HOME=$SANDBOX/config
    export XDG_CONFIG_DIRS=$SANDBOX/xdg  # never the host's /etc/xdg
    export PATH=$SANDBOX/bin:$PATH
    export HISTFILE='' SHELL_HISTORY=off
    unset NO_COLOR FORCE_COLOR CLICOLOR_FORCE COLUMNS FZF_PREVIEW_COLUMNS
    cd "$SANDBOX/run" || return 1
    if "$GLAVA" --version | grep -q standalone; then
        STANDALONE=1
        USERDIR=$SANDBOX/run/userconf
    else
        STANDALONE=0
        USERDIR=$SANDBOX/config/glava
    fi
    mkdir -p "$USERDIR"
    # without a sound server libpulse forks glava to start one, and without a session bus libdbus (libpulse's) does;
    # under AddressSanitizer such a fork can hang in malloc, and stays
    export DBUS_SESSION_BUS_ADDRESS=${DBUS_SESSION_BUS_ADDRESS:-unix:path=$SANDBOX/no-bus}
    printf 'autospawn = no\n' > "$SANDBOX/pulse-client.conf"
    export PULSE_CLIENTCONFIG=$SANDBOX/pulse-client.conf
}

# sandbox_procs: the glava, X servers, PulseAudio daemons, window managers (kwin_x11, its dbus-daemon, fakedesk) and
# python audio writers this test started that still run, found by the sandbox's
# XDG_CONFIG_HOME in their environment (every process a test starts inherits it, and keeps it once orphaned)
sandbox_procs() {
    local p
    for p in $(pgrep -u "$(id -u)" -x 'glava|Xvfb|xvfb-run|pulseaudio|kwin_x11|dbus-daemon|fakedesk|python3'); do
        # 2> first: the process can be gone before its environ is opened
        tr '\0' '\n' 2>/dev/null < "/proc/$p/environ" | grep -qxF "XDG_CONFIG_HOME=$SANDBOX/config" && echo "$p"
    done
}

# glava_teardown: remove the sandbox. A process the test left running (one a harness signalled wrongly, or that
# ignored its TERM) would run on and pile up across runs: given 5 s to finish on its own (an X server on a loaded
# CI runner can take over 2), any still there is stopped and fails the test.
glava_teardown() {
    local left=() status=0
    for _ in $(seq 50); do
        mapfile -t left < <(sandbox_procs)
        (( ${#left[@]} )) || break
        sleep 0.1
    done
    if (( ${#left[@]} )); then
        echo "left running after the test:"
        # the state and wait channel say whether it was slow to exit or stuck (and where)
        ps -o pid=,stat=,wchan:20=,args= -p "$(IFS=,; echo "${left[*]}")" | cut -c1-180
        kill -TERM "${left[@]}" 2>/dev/null
        for _ in $(seq 20); do [ -z "$(sandbox_procs)" ] && break; sleep 0.1; done
        kill -KILL "${left[@]}" 2>/dev/null
        status=1
    fi
    cd / && rm -rf "$SANDBOX"
    test_progress end
    return $status
}

# Create a user module named $1 (a directory with 1.frag)
make_user_module() {
    mkdir -p "$USERDIR/$1"
    printf 'out vec4 fragment;\nvoid main() { fragment = vec4(1.0); }\n' > "$USERDIR/$1/1.frag"
}

# A settings file for module $1 in the user directory, as `--list=defines -m $1` reads it: a shared block
# comment, a // comment, a value continued with a backslash, and a define after a blank line with no comment
make_user_settings() {
    cat > "$USERDIR/$1.glsl" <<'GLSL'
/* Bar width
   in pixels */
#define WIDTH PX(5)
#define GAP 1
// the color
#define COLOR @fg:mix(#3366b2, \
                      #a0a0b2, 0.5)

#define PLAIN 0
#if 0
#define HIDDEN_BY_IF 1
#endif
GLSL
}

# Fail when a line of the output is exactly $1
refute_line_in_output() {
    ! grep -qxF -- "$1" <<< "$output" || {
        echo "unexpected line: $1"
        echo "output:"
        echo "$output"
        return 1
    }
}

# Fail with $2 (or the output) unless $1 matches the whole output somewhere
assert_line_in_output() {
    grep -qxF -- "$1" <<< "$output" || {
        echo "expected line: $1"
        echo "output:"
        echo "$output"
        return 1
    }
}
