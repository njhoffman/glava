#!/usr/bin/env bats
# The gallery's demo mode (examples/gallery_demo.py) on Xvfb, and the preset editor (gallery_editor.py) with a fake rofi

load helpers

export BATS_TEST_TIMEOUT=${BATS_TEST_TIMEOUT:-300} # one that hangs ends, and says which

setup() {
    glava_setup
    EX=$SRCDIR/examples
    export GALLERY_STATE=$SANDBOX/gallery PYTHONDONTWRITEBYTECODE=1
    export GLAVA_GALLERY_CONFIG=$SANDBOX/mine
    mkdir -p "$GALLERY_STATE" "$SANDBOX/fake"
    export PATH=$SANDBOX/fake:$PATH
    # no test asks the user's own sound server, which can be slow to answer: one without outputs, until fake_audio
    printf '#!/bin/sh\nexit 1\n' | tee "$SANDBOX/fake/pactl" > "$SANDBOX/fake/parec"
    chmod +x "$SANDBOX/fake/pactl" "$SANDBOX/fake/parec"
    cd "$SRCDIR/glava"
}
teardown() { glava_teardown; }

# demo SCRIPT [PRESET]: the demo on Xvfb with generated audio while the bash SCRIPT drives it: `key NAME`, `is TEXT`
# (waits until demo.json has TEXT), `isnt TEXT`
demo() {
    command -v xvfb-run > /dev/null || skip "needs xvfb-run"
    command -v xdotool > /dev/null || skip "needs xdotool"
    python3 -c 'import gi; gi.require_version("Gtk", "3.0"); gi.require_foreign("cairo")' 2> /dev/null \
        || skip "needs GTK 3 for Python"
    : > "$GALLERY_STATE/synthetic"
    cat > "$SANDBOX/demo.sh" <<SH
json=$GALLERY_STATE/demo.json
is() { local _; for _ in {1..400}; do grep -qF -- "\$1" \$json 2>/dev/null && return; sleep 0.1; done; echo "never: \$1"; cat \$json "$SANDBOX/demo.log"; exit 1; }
isnt() { local _; for _ in {1..50}; do grep -qF -- "\$1" \$json || return 0; sleep 0.1; done; echo "still: \$1"; cat \$json; exit 1; }
# a key sent to a window about to be replaced is lost: wait for the one that stays
win() { is '"starting": false'; python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["window"])' \$json; }
key() { xdotool key --window \$(win) "\$1" 2> /dev/null; }
"$EX/gallery_demo.py" ${2:-} > "$SANDBOX/demo.log" 2>&1 &
pid=\$!
$1
kill \$pid 2>/dev/null; wait \$pid
SH
    GLAVA_WM_WAIT=0 run timeout 240 xvfb-run -a -s "-screen 0 800x700x24" bash "$SANDBOX/demo.sh" 3>&-
    [ "$status" -eq 0 ] || { echo "$output"; cat "$SANDBOX/demo.log"; return 1; }
}

@test "demo: steps through presets and styles with its keys, rates, and leaves nothing running" {
    GALLERY_DEMO_SECONDS=200 demo '
        is "\"preset\": \"bars\", \"style\": \"own\""; is "\"starting\": false"
        key Right;       is "\"preset\": \"bars-aurora\""
        key l;           is "\"preset\": \"bars-autogain\""
        key h;           is "\"preset\": \"bars-aurora\""
        sleep 1.5
        key L;           is "\"style\": \"aurora\""; is "Aurora 2/"
        key shift+Left;  is "\"style\": \"own\""
        key 3;           is "\\u2605\\u2605\\u2605"
        key question;    is "previous, next preset"
        key question;    isnt "previous, next preset"
        key i;           is "BLOOM_RADIUS"
        key i;           isnt "top-right"
        key i;           is "top-right"; isnt "BLOOM_RADIUS"
        key I;           is " FPS"
        key I;           is "Memory"
        key I;           isnt "top-left"
        key space;       is "\"paused\": true"
        key c;           is "\"styles\": true"
        key q
        for _ in {1..50}; do kill -0 $pid 2>/dev/null || break; sleep 0.1; done
        ! kill -0 $pid 2>/dev/null || { echo "q did not end it"; exit 1; }' bars
    grep -q $'^bars-aurora\town\t3\t' "$GLAVA_GALLERY_CONFIG/ratings.tsv" || { cat "$GLAVA_GALLERY_CONFIG/ratings.tsv"; return 1; }
    ! grep 'gallery: demo: ' "$SANDBOX/demo.log" || return 1 # an error in one of its callbacks
    [ ! -e "$GALLERY_STATE/demo.pid" ]
    [ ! -e "$GALLERY_STATE/demo.json" ]
    ! compgen -G "$GALLERY_STATE/demo.*/" || return 1
}

@test "demo: a fullscreen window hands over to the next preset, which is fullscreen too (i3 hides what opens under one)" {
    command -v i3 > /dev/null || skip "needs i3"
    printf '%s\n' 'font pango:monospace 8' 'for_window [class="GLava"] floating enable' > "$SANDBOX/i3.conf"
    unset I3SOCK
    GALLERY_DEMO_SECONDS=200 XDG_RUNTIME_DIR=$SANDBOX demo '
        i3 -c "'"$SANDBOX"'/i3.conf" > /dev/null 2>&1 & i3=$!
        trap "kill $i3" EXIT
        full() { xprop -id "$(win)" _NET_WM_STATE | grep -q FULLSCREEN; }
        is "\"preset\": \"bars\""; win > /dev/null
        for _ in {1..50}; do i3-msg "[title=\"GLava demo\"] fullscreen enable" > /dev/null 2>&1; full && break; sleep 0.1; done
        full || { echo "i3 did not make it fullscreen"; exit 1; }
        key Right; is "\"preset\": \"bars-aurora\""; full || { echo "the second is not fullscreen"; exit 1; }
        key Right; is "\"preset\": \"bars-autogain\""; full || { echo "the third is not fullscreen"; exit 1; }
        i3-msg "[title=\"GLava demo\"] fullscreen disable" > /dev/null
        for _ in {1..50}; do full || break; sleep 0.1; done
        key Right; is "\"preset\": \"bars-bass\""; ! full || { echo "the last is still fullscreen"; exit 1; }
        # fullscreen while the next one starts
        key Right
        i3-msg "[title=\"GLava demo\"] fullscreen enable" > /dev/null
        is "\"preset\": \"bars-bassline\""; win > /dev/null' bars
    ! grep "gallery: demo: " "$SANDBOX/demo.log" || return 1
}

@test "demo: goes on to the next preset by itself, past one that fails and one rated 0; a style in the same window" {
    mkdir -p "$SANDBOX/presets"
    printf '# title: %s\n# shows: x\n-m bars\n' A > "$SANDBOX/presets/a.preset"
    printf '# title: B\n# shows: x\n-m nosuch\n' > "$SANDBOX/presets/b.preset"
    printf '# title: C\n# shows: x\n-m bars\n' > "$SANDBOX/presets/c.preset"
    printf '# title: D\n# shows: x\n-m bars\n' > "$SANDBOX/presets/d.preset"
    GLAVA_GALLERY_DIR=$SANDBOX/presets "$EX/gallery_data.py" rate c own 0
    GLAVA_GALLERY_DIR=$SANDBOX/presets GALLERY_DEMO_SECONDS=2 demo '
        is "\"preset\": \"a\""
        is "\"preset\": \"d\""
        grep -q "nosuch" '"$GALLERY_STATE"'/failed.b || exit 1
        key space; is "\"paused\": true"; sleep 1
        w=$(win); key L; is "\"style\": \"aurora\""; sleep 2
        [ "$(win)" = "$w" ] || { echo "the style changed the window"; exit 1; }
        # an edit and the list'"'"'s change of style reach it, and a window closed ends it
        printf "{\"-D\": {\"AMPLIFY\": \"50\"}, \"-r\": {}}" > '"$GALLERY_STATE"'/edit.d
        is "s saves"; sleep 1; [ "$(win)" = "$w" ] || { echo "the edit changed the window"; exit 1; }
        key r; isnt "s saves"; [ ! -e '"$GALLERY_STATE"'/edit.d ] || exit 1
        GLAVA_GALLERY_CONFIG='"$GLAVA_GALLERY_CONFIG"' '"$EX"'/gallery_data.py style d fire; is "\"style\": \"fire\""'
}

@test "editor: every setting of every module has a kind it fits, and its choices are all there are" {
    run python3 - "$EX" <<'PY'
import sys
sys.path.insert(0, sys.argv[1])
import gallery_editor as e
seen = set()
for module in ("bars", "circle", "graph", "halo", "radial", "vu", "waterfall", "wave"):
    s = e.settings(module)
    assert len(s) > 8, (module, s)
    for name, default, about in s:
        seen.add(name)
        base = e.plain(default)
        assert "@" not in base, (module, name, base)
        assert e.wrong(name, default, base) is None, (module, name, base, e.wrong(name, default, base))
        assert about, (module, name)
        for v in e.suggestions(name, default, about):
            assert e.wrong(name, default, v) is None, (module, name, v)
        if base.isupper() and base.isalpha() and name not in e.CHOICES:
            assert base in seen | {"OUTLINE"} or base in {n for n, _, _ in s}, "%s: %s has choices" % (module, name)
assert set(e.CHOICES) <= seen, set(e.CHOICES) - seen
assert e.kind("PALETTE", "@fg:#cc3333, @fg2:(@fg:#cca0a0)") == "colors"
assert e.stops(e.plain("@fg:#cc3333, @fg2:(@fg:#cca0a0)")) == ["#cc3333", "#cca0a0"]
assert e.stops("vec4(1, 0, 0, 1), #fff000") == ["vec4(1, 0, 0, 1)", "#fff000"]
assert e.kind("AMPLIFY", "PX(@amplify:300)") == "pixels" and e.as_typed("AMPLIFY", "PX(@amplify:300)", "12.5") == "PX(12.5)"
assert e.wrong("BLOOM", "0", "0.5") and e.wrong("CENTER", "NONE", "BLOB") and e.wrong("COLOR", "#000000", "#12")
assert e.wrong("AMPLIFY", "PX(@amplify:300)", "PX(3") and e.wrong("PALETTE", "#000000", ", ".join(["#000000"] * 9))
assert len(e.requests()) > 15 and not any(r[0] in ("mod", "uniform") for r in e.requests())
PY
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

# replies LINE...: a rofi that gives each menu the next reply: ROW (the first row whose text has it), =TEXT (typed) or
# ESC; the rows each menu showed go to $SANDBOX/menus
replies() {
    printf '%s\n' "$@" > "$SANDBOX/replies"
    cat > "$SANDBOX/fake/rofi" <<'SH'
#!/usr/bin/env bash
d=$(dirname "$(dirname "$0")")
[[ $1 == -help ]] && { echo "-preview-cmd"; exit; }
mapfile -d $'\n' -t rows < <(tr -d '\0')
{ echo "== $*"; printf '%s\n' "${rows[@]}"; } >> "$d/menus"
reply=$(head -n 1 "$d/replies")
sed -i 1d "$d/replies"
[[ -z $reply || $reply == ESC ]] && exit 1
[[ $reply == =* ]] && { echo "-1 ${reply#=}"; exit; }
for i in "${!rows[@]}"; do [[ ${rows[i]} == *"$reply"* ]] && { echo "$i x"; exit; }; done
exit 1
SH
    chmod +x "$SANDBOX/fake/rofi"
}

@test "editor: changes a setting, the colors and a request, saves under a new name, over it and as a style" {
    replies C_LINE =7 ESC "Window, audio" setmirror true ESC ESC Colors '#6040ff' =#112233 "Add a color" '#ffffff' ESC Save =mymist ESC
    run "$EX/gallery_editor.py" radial-mist
    [ "$status" -eq 0 ] && [[ ${lines[-1]} == mymist ]] || { echo "$output"; cat "$SANDBOX/menus"; return 1; }
    run cat "$GLAVA_GALLERY_CONFIG/presets/mymist.preset"
    [[ $output == *$'# title: mymist\n# shows: your own, from radial-mist\n-m radial\n'* && $output == *"-D CENTER=MIST"* \
        && $output == *"-D C_LINE=PX(7)"* && $output == *"-r setmirror true"* \
        && $output == *"-D PALETTE=#112233, #ff60c0, #ffffff"* ]] || { echo "$output"; cat "$SANDBOX/menus"; return 1; }
    grep -q 'Takes a number of pixels' "$SANDBOX/menus" || { cat "$SANDBOX/menus"; return 1; }
    # over it, with the colors of the style it is in; then a style of them
    replies COLOR_MODE LEVEL ESC Colors "Save these" =plum ESC Save "mymist" ESC
    run "$EX/gallery_editor.py" mymist fire
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    run cat "$GLAVA_GALLERY_CONFIG/presets/mymist.preset"
    [[ $output == *"-D COLOR_MODE=LEVEL"* && $output == *"-D PALETTE=#ff3010, #ff9020, #ffe070"* ]] || { echo "$output"; return 1; }
    [ "$(cat "$GLAVA_GALLERY_CONFIG/styles/plum.style" | tr '\n' '|')" = "# title: plum|# kind: static|-D COLOR_MODE=LEVEL|-D PALETTE=#ff3010, #ff9020, #ffe070|" ] \
        || { cat "$GLAVA_GALLERY_CONFIG/styles/plum.style"; return 1; }
    # a wrong value is refused, and reset drops the edits
    replies BLOOM =nonsense =30 ESC Reset ESC
    run "$EX/gallery_editor.py" mymist
    grep -q 'BLOOM takes a whole number' "$SANDBOX/menus" && [ ! -e "$GALLERY_STATE/edit.mymist" ] || { cat "$SANDBOX/menus"; return 1; }
    # another preset is not overwritten without asking
    replies BLOOM =30 ESC Save =bars "Keep it" ESC
    run "$EX/gallery_editor.py" mymist
    [ ! -e "$GLAVA_GALLERY_CONFIG/presets/bars.preset" ]
    [ -e "$GALLERY_STATE/edit.mymist" ]
}

@test "editor: a style's colors are applied in one step, so the preview starts again once" {
    staying_glava
    "$EX/gallery.sh" --run add bars 3>&-
    [ "$(wc -l < "$SANDBOX/glava.log")" = 1 ]
    replies Colors Fire ESC ESC
    run "$EX/gallery_editor.py" bars 3>&-
    [ "$(wc -l < "$SANDBOX/glava.log")" = 2 ] || { cat "$SANDBOX/glava.log" "$SANDBOX/menus"; return 1; }
    [[ $(tail -n 1 "$SANDBOX/glava.log") == *"PALETTE=#ff3010, #ff9020, #ffe070"* ]] || { cat "$SANDBOX/glava.log"; return 1; }
    "$EX/gallery.sh" --close-all
}

@test "editor: a new preset, and one with a module of its own keeps it" {
    replies wave =myown AMPLIFY =200 ESC Save myown ESC
    run "$EX/gallery_editor.py"
    [ "$status" -eq 0 ] && [[ ${lines[-1]} == myown ]] || { echo "$output"; cat "$SANDBOX/menus"; return 1; }
    [ "$(tr '\n' '|' < "$GLAVA_GALLERY_CONFIG/presets/myown.preset")" = "# title: myown|# shows: your own|-m wave|-D AMPLIFY=PX(200)|" ] \
        || { cat "$GLAVA_GALLERY_CONFIG/presets/myown.preset"; return 1; }
    "$EX/gallery_data.py" save two-pass-glow myglow own
    [ -f "$GLAVA_GALLERY_CONFIG/presets/myglow/glow/2.frag" ]
    [ "$("$EX/gallery_data.py" args myglow | tr '\0' '|')" = "-m|glow|" ]
    run "$EX/gallery_data.py" save bars ../bad own
    [ "$status" -ne 0 ]
    [[ $output == *"a name is"* ]]
}

@test "gallery: a file that cannot be read is skipped with a warning, and check names it" {
    mkdir -p "$GLAVA_GALLERY_CONFIG/presets" "$GLAVA_GALLERY_CONFIG/styles"
    printf '# title: caf\xe9\n-m bars\n' > "$GLAVA_GALLERY_CONFIG/presets/latin.preset"
    ln -s /nonexistent "$GLAVA_GALLERY_CONFIG/presets/dangling.preset"
    printf '# title: \xff\n' > "$GLAVA_GALLERY_CONFIG/styles/bad.style"
    run "$EX/gallery_data.py" rows
    [ "$status" -eq 0 ]
    [[ $output == *"skipping "*"latin.preset: not UTF-8 text"* ]] || { echo "$output"; return 1; }
    [[ $output == *"skipping "*"dangling.preset: No such file"* ]] || { echo "$output"; return 1; }
    [[ $output == *$'\nbars\t'* ]] || { echo "$output"; return 1; }
    run "$EX/gallery_data.py" check
    [ "$status" -eq 1 ]
    [ "${#lines[@]}" -eq 3 ] || { echo "$output"; return 1; }
    rm -r "$GLAVA_GALLERY_CONFIG"
    run "$EX/gallery_data.py" check
    [ "$status" -eq 0 ]
    [ -z "$output" ] || { echo "$output"; return 1; }
}

@test "gallery: rating keeps the lines of ratings.tsv it does not understand, bad bytes too" {
    mkdir -p "$GLAVA_GALLERY_CONFIG"
    printf '# my notes caf\xe9\nbars\tfire\t2\t2026-01-01\nbars\tfire\tseven\n' > "$GLAVA_GALLERY_CONFIG/ratings.tsv"
    "$EX/gallery_data.py" rate bars own 3
    printf '# my notes caf\xe9\nbars\tfire\tseven\nbars\tfire\t2\t2026-01-01\nbars\town\t3\t%s\n' "$(date +%F)" \
        | cmp - "$GLAVA_GALLERY_CONFIG/ratings.tsv"
}

@test "gallery: a style rated 0 can be chosen, and its rating undone, while the hidden ones are shown" {
    "$EX/gallery_data.py" rate bars fire 0
    run "$EX/gallery_data.py" style bars fire
    [ "$status" -eq 1 ]
    : > "$GALLERY_STATE/hidden"
    run "$EX/gallery_data.py" style bars fire
    [ "$output" = fire ] || { echo "$output"; return 1; }
    "$EX/gallery.sh" --rate bars -
    rm "$GALLERY_STATE/hidden"
    run "$EX/gallery_data.py" styles bars
    [[ $output == *$'\nfire\t'* ]] || { echo "$output"; return 1; }
}

@test "gallery: saving colors edited over a style selects the preset's own, and one form of a preset stays" {
    "$EX/gallery_data.py" style bars fire
    echo '{"-D": {"COLOR_MODE": "LEVEL"}, "-r": {}}' > "$GALLERY_STATE/edit.bars"
    "$EX/gallery_data.py" save bars bars fire
    [ "$("$EX/gallery_data.py" style bars)" = own ]
    [[ $("$EX/gallery_data.py" args bars | tr '\0' '|') == *"-D|COLOR_MODE=LEVEL|"* ]]
    # a style stays selected when only other settings changed
    "$EX/gallery_data.py" style bars fire
    echo '{"-D": {"AMPLIFY": "50"}, "-r": {}}' > "$GALLERY_STATE/edit.bars"
    "$EX/gallery_data.py" save bars bars fire
    [ "$("$EX/gallery_data.py" style bars)" = fire ]
    # x/preset, then x.preset over it, then the other way round: the last one saved is the one both read
    "$EX/gallery_data.py" save two-pass-glow x own
    "$EX/gallery_data.py" save bars x own
    [ "$("$EX/gallery_data.py" file x)" = "$GLAVA_GALLERY_CONFIG/presets/x.preset" ]
    [ "$("$EX/gallery.sh" --args x | tr '\0' '|')" = "$("$EX/gallery_data.py" args x | tr '\0' '|')" ]
    [ -f "$GLAVA_GALLERY_CONFIG/presets/x/preset.bak" ]
    "$EX/gallery_data.py" save two-pass-glow x own
    [ "$("$EX/gallery_data.py" file x)" = "$GLAVA_GALLERY_CONFIG/presets/x/preset" ]
    [ -f "$GLAVA_GALLERY_CONFIG/presets/x.preset.bak" ]
}

# a glava that logs its arguments and stays up; what the editor asks it (--list=...) the real one answers
staying_glava() {
    cat > "$SANDBOX/fake/glava-fake" <<SH
#!/usr/bin/env bash
[[ \$1 != --list* ]] || exec "$GLAVA" "\$@"
printf '%s\\n' "\$*" >> "$SANDBOX/glava.log"
exec sleep 60
SH
    chmod +x "$SANDBOX/fake/glava-fake"
    export GLAVA_GALLERY_RUN=$SANDBOX/fake/glava-fake GLAVA=$SANDBOX/fake/glava-fake GALLERY_START_WAIT=0.2
}

@test "gallery: refresh and reset run a preset again in its own window, and only one that is running" {
    staying_glava
    local g=$EX/gallery.sh
    "$g" --refresh bars 3>&-
    [ ! -e "$SANDBOX/glava.log" ]
    "$g" --run add bars 3>&-
    "$g" --run add wave 3>&-
    echo '{"-D": {"AMPLIFY": "123"}, "-r": {}}' > "$GALLERY_STATE/edit.bars"
    "$g" --refresh bars 3>&-
    [ "$(cat "$GALLERY_STATE/w0/name") $(cat "$GALLERY_STATE/w1/name")" = "bars wave" ]
    [ "$(wc -l < "$SANDBOX/glava.log")" = 3 ]
    [[ $(tail -n 1 "$SANDBOX/glava.log") == *"-m bars"*"AMPLIFY=123"* ]] || { cat "$SANDBOX/glava.log"; return 1; }
    "$g" --reset bars 3>&-
    [ ! -e "$GALLERY_STATE/edit.bars" ]
    [ "$(wc -l < "$SANDBOX/glava.log")" = 4 ]
    [[ $(tail -n 1 "$SANDBOX/glava.log") == *"-m bars"* && $(tail -n 1 "$SANDBOX/glava.log") != *AMPLIFY=123* ]] \
        || { cat "$SANDBOX/glava.log"; return 1; }
    run "$g" --reset nosuch
    [ "$status" -ne 0 ]
    "$g" --close-all
    run compgen -G "$GALLERY_STATE/w*"
    [ -z "$output" ]
}

@test "gallery: --save writes the edits, with the colors of the style shown, under the name typed" {
    "$EX/gallery_data.py" style bars fire
    echo '{"-D": {"COLOR_MODE": "LEVEL"}, "-r": {}}' > "$GALLERY_STATE/edit.bars"
    replies ESC
    run "$EX/gallery.sh" --save bars
    [ "$status" -eq 1 ]
    [ ! -e "$GLAVA_GALLERY_CONFIG/presets" ]
    [ -e "$GALLERY_STATE/edit.bars" ]
    replies =mybars
    run "$EX/gallery.sh" --save bars
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    run cat "$GLAVA_GALLERY_CONFIG/presets/mybars.preset"
    [[ $output == *"-D COLOR_MODE=LEVEL"* && $output == *"-D PALETTE=#ff3010, #ff9020, #ffe070"* ]] || { echo "$output"; return 1; }
}

@test "gallery: ctrl-d's command starts the demo in place of the windows, stops it, and keeps why it failed" {
    command -v xvfb-run > /dev/null || skip "needs xvfb-run"
    python3 -c 'import gi; gi.require_version("Gtk", "3.0"); gi.require_foreign("cairo")' 2> /dev/null \
        || skip "needs GTK 3 for Python"
    : > "$GALLERY_STATE/synthetic"
    cat > "$SANDBOX/toggle.sh" <<SH
s=$GALLERY_STATE
mkdir "\$s/w0"; echo wave > "\$s/w0/name"; sleep 60 & echo \$! > "\$s/w0/pid"
"$EX/gallery.sh" --toggle-demo bars 3>&-
[[ ! -e \$s/w0 ]] || { echo "the window stayed"; exit 1; }
pid=\$(cat "\$s/demo.pid") || { cat "\$s/demo.log"; exit 1; }
for _ in {1..300}; do grep -q '"preset": "bars"' "\$s/demo.json" 2>/dev/null && break; sleep 0.1; done
grep -q '"preset": "bars"' "\$s/demo.json" || { cat "\$s/demo.log"; exit 1; }
"$EX/gallery.sh" --toggle-demo bars 3>&-
[[ ! -e \$s/demo.pid && ! -e \$s/demo.json ]] || { echo "left: \$(ls "\$s")"; exit 1; }
[[ \$(ps -o stat= -p \$pid) != [!Z]* ]] || { echo "still running"; exit 1; }
SH
    GLAVA_WM_WAIT=0 run timeout 60 xvfb-run -a -s "-screen 0 800x700x24" bash "$SANDBOX/toggle.sh" 3>&-
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    # without a display it ends at once: the preview says why
    DISPLAY='' WAYLAND_DISPLAY='' "$EX/gallery.sh" --toggle-demo bars 3>&-
    [ -s "$GALLERY_STATE/failed.bars" ]
    run "$EX/gallery.sh" --preview bars
    [[ $output == *"The last run failed:"* ]] || { echo "$output"; return 1; }
}

@test "gallery: a list left open outlives a change of the script" {
    mkdir "$SANDBOX/copy"
    cp -r "$SRCDIR/examples" "$SRCDIR/presets" "$SRCDIR/styles" "$SRCDIR/shaders" "$SANDBOX/copy/"
    # an fzf that is open while the script gains a line, as an update or an edit in place would give it
    cat > "$SANDBOX/fake/fzf" <<SH
#!/usr/bin/env bash
case \$1 in --version) echo "0.60.0 (fake)"; exit ;; --help) echo "--listen=SOCKET"; exit ;; --man) exit ;; esac
cat > /dev/null
text=\$(sed 's/^running_slots() {/# a line more (of some length, as an edit adds)\n&/' "$SANDBOX/copy/examples/gallery.sh")
printf '%s\n' "\$text" > "$SANDBOX/copy/examples/gallery.sh"
exit 130
SH
    chmod +x "$SANDBOX/fake/fzf"
    run env -u GALLERY_STATE "$SANDBOX/copy/examples/gallery.sh"
    grep -q '^# a line more' "$SANDBOX/copy/examples/gallery.sh"
    [ "$status" -eq 0 ] || { echo "$status: $output"; return 1; }
    [[ $output != *"syntax error"* ]] || { echo "$output"; return 1; }
}

# a PulseAudio whose default output is silent while another, `relay`, plays; $SANDBOX/hush silences that too, and
# $SANDBOX/loud has the default output play
fake_audio() {
    export GALLERY_HEAR_SECONDS=20 # the fake one ends by itself; on a loaded machine it takes longer than half a second
    cat > "$SANDBOX/fake/pactl" <<'SH'
#!/usr/bin/env bash
case "$*" in
    get-default-sink) echo card ;;
    "-f json list sinks") echo '[{"index":1,"name":"card","description":"Sound card"},{"index":2,"name":"relay","description":"relay from afar"}]' ;;
    "-f json list sink-inputs") echo '[{"sink":1,"corked":false},{"sink":2,"corked":false}]' ;;
esac
SH
    cat > "$SANDBOX/fake/parec" <<'SH'
#!/usr/bin/env bash
d=$(dirname "$(dirname "$0")")
from=/dev/zero
[[ $* != *relay.monitor* || -e $d/hush ]] || from=/dev/urandom
[[ $* != *card.monitor* || ! -e $d/loud ]] || from=/dev/urandom
head -c 4000 $from
SH
    chmod +x "$SANDBOX/fake/pactl" "$SANDBOX/fake/parec"
}

@test "gallery: automatic audio is the default output while it plays, else the one that does, and stays in a pause" {
    fake_audio
    local audio=$EX/gallery_audio.py
    "$audio" now
    [ "$("$audio" label)" = "auto, relay from afar" ]
    [ "$("$audio" args | tr '\0' '|')" = '-r|setsource "relay.monitor"|' ]
    : > "$SANDBOX/hush"; "$audio" now # between two songs
    [ "$("$audio" label)" = "auto, relay from afar (silent)" ]
    : > "$SANDBOX/loud"; "$audio" now
    [ "$("$audio" label)" = "auto, Sound card" ]
    [ -z "$("$audio" args | tr '\0' '|')" ] # glava follows the default output by itself
    "$audio" next; [ "$(< "$GALLERY_STATE/audio")" = card ]
    [ "$("$audio" args | tr '\0' '|')" = '-r|setsource "card.monitor"|' ]
    # no PulseAudio tools at all: the default output
    printf '#!/bin/sh\nexit 127\n' > "$SANDBOX/fake/pactl"
    rm "$GALLERY_STATE/audio" "$GALLERY_STATE/audio.now"; "$audio" now
    [ "$("$audio" label)" = "default output" ]
    [ -z "$("$audio" args | tr '\0' '|')" ]
}

@test "gallery: open windows follow the audio, by alt-a and when another output starts to play" {
    fake_audio
    staying_glava
    "$EX/gallery_audio.py" now
    "$EX/gallery.sh" --run add bars 3>&-
    local pid=$(< "$GALLERY_STATE/w0/pid") _
    "$EX/gallery.sh" --toggle-audio > /dev/null 3>&-  # relay, named: the window is a new one
    [ "$(< "$GALLERY_STATE/w0/pid")" != "$pid" ] || [ -e "$GALLERY_STATE/w1" ] || { ls -R "$GALLERY_STATE"; return 1; }
    ! kill -0 "$pid" 2> /dev/null || [[ $(ps -o stat= -p "$pid") == Z* ]]
    rm "$GALLERY_STATE/audio"
    "$EX/gallery.sh" --audio-changed windows 3>&-
    pid=$(cat "$GALLERY_STATE"/w*/pid)
    GALLERY_AUDIO_SECONDS=0.3 timeout 20 "$EX/gallery_audio.py" watch $$ 3>&- &
    local watcher=$!
    sleep 1; : > "$SANDBOX/loud"
    for _ in {1..80}; do [ "$(cat "$GALLERY_STATE"/w*/pid 2> /dev/null)" = "$pid" ] || break; sleep 0.1; done
    kill $watcher
    [ "$(cat "$GALLERY_STATE"/w*/pid)" != "$pid" ] || { echo "the window stayed on the silent output"; return 1; }
    "$EX/gallery.sh" --close-all
}

# on_xvfb SCRIPT: the bash SCRIPT on a display of its own, where GTK for Python is there
on_xvfb() {
    command -v xvfb-run > /dev/null || skip "needs xvfb-run"
    command -v xdotool > /dev/null || skip "needs xdotool"
    python3 -c 'import gi; gi.require_version("Gtk", "3.0"); gi.require_foreign("cairo")' 2> /dev/null \
        || skip "needs GTK 3 for Python"
    printf '%s\n' "$1" > "$SANDBOX/x.sh"
    # -noreset: a server that resets as its last window goes refuses one that opens then
    GLAVA_WM_WAIT=0 run timeout 150 xvfb-run -a -s "-screen 0 800x700x24 -noreset" bash "$SANDBOX/x.sh" 3>&-
}

@test "gallery: a preset's name is over its window, and goes with it" {
    : > "$GALLERY_STATE/synthetic"
    export EX
    # shellcheck disable=SC2016 # for the script
    on_xvfb '
        "$EX/gallery_label.py" 2> "$GALLERY_STATE/label.log" & label=$!
        names() { xdotool search --onlyvisible --classname "^glava-demo$" 2> /dev/null | wc -l; }
        want() { for _ in {1..200}; do [[ $(names) == "$1" ]] && return; sleep 0.1; done; echo "$(names) names, not $1"; cat "$GALLERY_STATE/label.log"; exit 1; }
        "$EX/gallery.sh" --run add bars; want 1
        "$EX/gallery.sh" --run add wave; want 2
        "$EX/gallery.sh" --toggle-labels; want 0
        "$EX/gallery.sh" --toggle-labels; want 2
        "$EX/gallery.sh" --close-all; want 0
        mv "$GALLERY_STATE" "$GALLERY_STATE.gone"
        for _ in {1..50}; do kill -0 $label 2> /dev/null || exit 0; sleep 0.1; done
        echo "it outlives the gallery"; kill $label; exit 1'
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

@test "gallery --test: passes what draws, and names an empty window, a broken module and a style" {
    mkdir -p "$SANDBOX/presets"
    cp "$SRCDIR/presets/bars.preset" "$SANDBOX/presets/"
    printf '# title: Empty\n# styles: none\n-m bars\n-D COLOR=vec4(0.0)\n-D OUTLINE=vec4(0.0)\n' > "$SANDBOX/presets/empty.preset"
    printf '# title: Broken\n# styles: none\n-m broken\n' > "$SANDBOX/presets/broken.preset"
    mkdir "$SANDBOX/styles"; cp "$SRCDIR/styles/fire.style" "$SANDBOX/styles/"
    export EX GLAVA_GALLERY_DIR=$SANDBOX/presets GLAVA_GALLERY_STYLES=$SANDBOX/styles
    # shellcheck disable=SC2016 # for the script
    on_xvfb '"$EX/gallery.sh" --test --jobs=2 --keep="$GALLERY_STATE/kept"'
    [ "$status" -eq 1 ] || { echo "$status: $output"; return 1; }
    [[ $output == *"FAIL  empty, own: nothing drawn"* && $output == *"FAIL  broken, own: glava ended"* \
        && $output == *"4 run, 2 failed"* ]] || { echo "$output"; return 1; }
    [ -s "$GALLERY_STATE/kept/empty.own.png" ]
    [ -s "$GALLERY_STATE/kept/broken.own.log" ]
    run "$EX/gallery_test.py" --jobs=0
    [ "$status" -ne 0 ]
}

@test "gallery --bench: measures presets, names one that fails, and keeps the numbers for the preview" {
    mkdir -p "$SANDBOX/presets"
    cp "$SRCDIR/presets/bars.preset" "$SRCDIR/presets/wave.preset" "$SANDBOX/presets/"
    printf '# title: Broken\n# styles: none\n-m broken\n' > "$SANDBOX/presets/broken.preset"
    export EX GLAVA_GALLERY_DIR=$SANDBOX/presets XDG_STATE_HOME=$SANDBOX/state
    run "$EX/gallery.sh" --bench --show
    [ "$status" -eq 1 ]
    [[ $output == *"nothing measured yet"* ]] || { echo "$output"; return 1; }
    on_xvfb '"$EX/gallery.sh" --bench --runs=1 --size=200x150'
    [ "$status" -eq 1 ] || { echo "$status: $output"; return 1; }
    [[ $output == *"FAIL  broken: "* && $output == *"preset "*"60 fps"* ]] || { echo "$output"; return 1; }
    run "$EX/gallery.sh" --show
    [[ $(grep -cE '^(bars|wave) +[0-9.]+ ms ' <<< "$output") == 2 ]] || { echo "$output"; return 1; }
    NO_COLOR=1 run "$EX/gallery.sh" --preview bars
    [[ $output == *" ms a frame at 200x150 ("*" of 2, cheapest first), "* ]] || { echo "$output"; return 1; }
    run "$EX/gallery.sh" --bench --runs=0
    [ "$status" -ne 0 ]
}

@test "gallery web: serves the presets, changes a window live, saves, exports, records clips, and refuses other sites" {
    : "${GLAVA:?}"
    cat > "$SANDBOX/fake/backdrop" <<SH
#!/bin/sh
{ echo "\$*"; [ "\$3" = --clear ] || cat "\$3"; } > "$SANDBOX/backdrop.\$2\$( [ "\$3" != --clear ] || echo .clear)"
if [ "\$2" = import ]; then echo "Preset \$4 added"; else echo "Bars shows on the desktop, unsaved"; echo "  more"; fi
SH
    chmod +x "$SANDBOX/fake/backdrop"
    mkdir -p "$SANDBOX/presets"
    cp "$SRCDIR/presets/bars.preset" "$SRCDIR/presets/wave.preset" "$SANDBOX/presets/"
    fake_audio
    export EX GLAVA_GALLERY_DIR=$SANDBOX/presets XDG_CACHE_HOME=$SANDBOX/cache XDG_STATE_HOME=$SANDBOX/state
    # shellcheck disable=SC2016 # for the script
    on_xvfb 'python3 "$EX/../tests/gallery_web_client.py"'
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ $(< "$SANDBOX/backdrop.import") == "visualizer import "*" from-glava"* ]] || { cat "$SANDBOX/backdrop.import"; return 1; }
    [[ $(< "$SANDBOX/backdrop.try") == "visualizer try "*"/bars.preset"* ]] || { cat "$SANDBOX/backdrop.try"; return 1; }
    [ "$(< "$SANDBOX/backdrop.try.clear")" = "visualizer try --clear" ]
    grep -qxF -- "-D BAR_WIDTH=PX(20)" "$SANDBOX/backdrop.import"
    grep -qxF -- "-D BAR_WIDTH=PX(20)" "$SANDBOX/backdrop.try"
    grep -qxF -- "-D BAR_WIDTH=PX(20)" "$GLAVA_GALLERY_CONFIG/presets/mine.preset"
    grep -qxF -- "# title: Mine" "$GLAVA_GALLERY_CONFIG/presets/mine.preset"
    run "$EX/gallery.sh" web --port=99999
    [ "$status" -ne 0 ]
}

@test "gallery: every key's command in the list does what it says, and fzf takes the bindings" {
    fake_audio
    local real key cmd bind state=$GALLERY_STATE pressed=(ctrl-d) # ctrl-d's has a test of its own
    real=$(command -v fzf || true)
    staying_glava
    # an fzf that notes its arguments and the list, and leaves; its version is the real one's, which checks them below
    if [[ -n $real ]]; then "$real" --version; else echo "0.60.0 (fake)"; fi > "$SANDBOX/fzf.version" 2> /dev/null
    cat > "$SANDBOX/fake/fzf" <<'SH'
#!/usr/bin/env bash
d=$(dirname "$(dirname "$0")")
case $1 in --version) cat "$d/fzf.version"; exit ;; --help) echo "--listen=SOCKET"; exit ;; esac
# the menu of actions: the one in `pick`
for a in "$@"; do [[ $a != --border-label=*': actions ' ]] || { grep -m 1 "^$(< "$d/pick")"$'\t'; exit; }; done
printf '%s\0' "$@" > "$d/fzf.args"
cat > "$d/fzf.rows"
exit 130
SH
    chmod +x "$SANDBOX/fake/fzf"
    env -u GALLERY_STATE "$EX/gallery.sh"
    grep -q '^bars' "$SANDBOX/fzf.rows"
    if [[ -n $real ]]; then
        local args=() a
        while IFS= read -r -d '' a; do [[ $a == --listen=* ]] || args+=("$a"); done < "$SANDBOX/fzf.args"
        run "$real" "${args[@]}" --filter=wave < "$SANDBOX/fzf.rows"
        [ "$status" -eq 0 ] || { echo "fzf: $output"; return 1; }
    fi
    # press KEY: runs the command its binding has, on the preset bars
    press() {
        bind=$(tr '\0' '\n' < "$SANDBOX/fzf.args" | sed -n "s/^--bind=${1//\\/\\\\}://p")
        [ -n "$bind" ] || { echo "no binding for $1"; return 1; }
        cmd=${bind#*(}; cmd=${cmd%%)*}
        pressed+=("$1")
        GALLERY_STATE=$state run bash -c "${cmd//\{1\}/bars}" < /dev/null 3>&-
        [ "$status" -ne 2 ] || { echo "$1: $cmd: $output"; return 1; }
    }
    rating() { "$EX/gallery_data.py" styles bars | sed -n 's/^own\t.*\t//p'; }
    windows() { cat "$state"/w*/name 2> /dev/null | wc -l; }
    press enter; [ "$(windows)" = 1 ]
    press alt-enter; [ "$(windows)" = 2 ]
    press ctrl-x; [ "$(windows)" = 0 ]
    press shift-right; [ "$("$EX/gallery_data.py" style bars)" != own ]
    press shift-left; [ "$("$EX/gallery_data.py" style bars)" = own ]
    for key in 1 2 3; do press "alt-$key"; [ "$(rating)" = "$key" ] || { echo "alt-$key: $(rating)"; return 1; }; done
    press alt-r; [[ $output == *bars* ]] || { echo "$output"; return 1; }
    press alt-bspace; [ -z "$(rating)" ]
    press alt-0; [ "$(rating)" = 0 ]
    press alt-h; [ -e "$state/hidden" ] || { ls "$state"; return 1; }
    press alt-bspace
    press alt-a; [ "$(< "$state/audio")" = relay ]; [[ $output == *"audio: relay from afar"* ]]
    press alt-a; [ -e "$state/synthetic" ]
    press alt-a; [ ! -e "$state/synthetic" ] && [ ! -e "$state/audio" ]
    press f1; [ -e "$state/keys" ]
    run "$EX/gallery.sh" --preview bars; [[ $output == *ctrl-x*"close every window"* ]] || { echo "$output"; return 1; }
    press f1; [ ! -e "$state/keys" ]
    press alt-l; [ -e "$state/nolabels" ]
    press alt-l; [ ! -e "$state/nolabels" ]
    echo 'rate 2' > "$SANDBOX/pick"; press 'ctrl-\'; [ "$(rating)" = 2 ] || { echo "$output"; return 1; }
    press alt-bspace
    echo '{"-D": {"AMPLIFY": "50"}, "-r": {}}' > "$state/edit.bars"
    replies =keyed; press alt-s; [ -e "$GLAVA_GALLERY_CONFIG/presets/keyed.preset" ]
    echo '{"-D": {"AMPLIFY": "50"}, "-r": {}}' > "$state/edit.bars"
    press alt-u; [ ! -e "$state/edit.bars" ]
    : > "$SANDBOX/menus"
    replies ESC; press ctrl-e; [ -s "$SANDBOX/menus" ]
    : > "$SANDBOX/menus"
    replies ESC; press alt-N; [ -s "$SANDBOX/menus" ]
    fake_clip
    press ctrl-y; [ "$(< "$SANDBOX/clip")" = bars ]; [[ $output == *"copied bars"* ]]
    press alt-y; [ "$(< "$SANDBOX/clip")" = "glava -m bars" ] || { cat "$SANDBOX/clip"; return 1; }
    press ctrl-r; [[ $output == *bars* ]]
    # a new binding needs a line above
    diff <(printf '%s\n' "${pressed[@]}" | sort -u) <(tr '\0' '\n' < "$SANDBOX/fzf.args" | sed -n 's/^--bind=\([^:]*\):.*/\1/p' | sort)
}

# fake_clip: a clipboard that is the file $SANDBOX/clip
fake_clip() {
    printf '#!/bin/sh\ncat > "%s/clip"\n' "$SANDBOX" | tee "$SANDBOX/fake/xsel" > "$SANDBOX/fake/wl-copy"
    chmod +x "$SANDBOX/fake/xsel" "$SANDBOX/fake/wl-copy"
}

@test "gallery: the bar says which switches are on, and the keys are fzf's own elsewhere" {
    fake_audio
    unset NO_COLOR
    local on=$'\e[38;5;43m' off=$'\e[38;5;240m'
    run "$EX/gallery.sh" --status-line
    [[ $output == "${off}demo"*"${on}names"*"${off}hidden"*"audio: "*"${off}f1 keys"* ]] || { echo "$output"; return 1; }
    "$EX/gallery.sh" --toggle-labels
    "$EX/gallery.sh" --toggle-hidden
    "$EX/gallery.sh" --toggle-keys
    run "$EX/gallery.sh" --status-line
    [[ $output == "${off}demo"*"${off}names"*"${on}hidden"*"${on}f1 keys"* ]] || { echo "$output"; return 1; }
    # sorting and moving: fzf's defaults, and what people bind in their own options
    # in the list a preset's name has its module's color
    run env GALLERY_COLOR=1 "$EX/gallery.sh" --rows
    [[ ${lines[0]} == *$'\e[38;5;75mbars '* && $output == *$'\e[38;5;80mwave '* ]] || { echo "${lines[0]@Q}"; return 1; }
    ! grep -nE -- '--bind="(ctrl-s|ctrl-[fbupnwg]|alt-[nbfwg]):' "$EX/gallery.sh" || return 1
}

@test "gallery: the list has the look of the user's fzf options, and one of its own only without any" {
    fake_audio
    cat > "$SANDBOX/fake/fzf" <<'SH'
#!/usr/bin/env bash
case $1 in --version) echo "0.60.0 (test)"; exit ;; --help|--man) exit ;; esac
printf '%s\n' "$@" > "$(dirname "$(dirname "$0")")/fzf.args"
cat > /dev/null
exit 130
SH
    chmod +x "$SANDBOX/fake/fzf"
    local look='^--(color|border|layout|info|pointer|prompt|highlight-line)(=|$)'
    echo '--color=fg:1' > "$SANDBOX/fzfrc"
    unset FZF_DEFAULT_OPTS FZF_DEFAULT_OPTS_FILE
    FZF_DEFAULT_OPTS_FILE=$SANDBOX/fzfrc env -u GALLERY_STATE "$EX/gallery.sh" < /dev/null
    ! grep -E -- "$look" "$SANDBOX/fzf.args" || return 1
    FZF_DEFAULT_OPTS=--color=fg:1 env -u GALLERY_STATE "$EX/gallery.sh" < /dev/null
    ! grep -E -- "$look" "$SANDBOX/fzf.args" || return 1
    env -u GALLERY_STATE "$EX/gallery.sh" < /dev/null
    grep -qx -- '--layout=reverse' "$SANDBOX/fzf.args"
    ! grep -E -- '^--(color|prompt)=' "$SANDBOX/fzf.args" || return 1
}

@test "gallery: an older fzf gets only the options it knows" {
    fake_audio
    unset FZF_DEFAULT_OPTS FZF_DEFAULT_OPTS_FILE
    cat > "$SANDBOX/fake/fzf" <<'SH'
#!/usr/bin/env bash
d=$(dirname "$(dirname "$0")")
case $1 in --version) cat "$d/fzf.version"; exit ;; --help) exit ;; esac
printf '%s\n' "$@" > "$d/fzf.args"
cat > /dev/null
exit 130
SH
    chmod +x "$SANDBOX/fake/fzf"
    local version info highlight
    while read -r version info highlight; do
        echo "$version (test)" > "$SANDBOX/fzf.version"
        env -u GALLERY_STATE "$EX/gallery.sh" < /dev/null
        grep -qx -- "--info=$info" "$SANDBOX/fzf.args" || { echo "$version: no $info"; return 1; }
        [ "$(grep -cx -- --highlight-line "$SANDBOX/fzf.args")" = "$highlight" ] || { echo "$version: highlight"; return 1; }
    done <<'EOF'
0.40.0 inline 0
0.44.1 inline-right 0
0.52.0 inline-right 1
1.0.0 inline-right 1
EOF
}

@test "gallery: the preview is whole without installed shaders" {
    # not next to the sandbox's own shaders, which it would find
    mkdir -p "$SANDBOX/alone/ex"
    cp "$EX"/gallery*.{sh,py} "$SANDBOX/alone/ex/"
    HOME=$SANDBOX XDG_CONFIG_DIRS=$SANDBOX/none GLAVA_SHADERS='' GLAVA_GALLERY_DIR=$SRCDIR/presets \
        GLAVA_GALLERY_STYLES=$SRCDIR/styles run "$SANDBOX/alone/ex/gallery.sh" --preview radial-mist
    [ "$status" -eq 0 ] || { echo "$status: $output"; return 1; }
    [[ $output == *"#define CENTER MIST"*$'\n'*"glava -m radial"* ]] || { echo "$output"; return 1; }
}

@test "demo: goes on past a preset it cannot copy and one deleted meanwhile; a SIGKILL leaves no glava behind" {
    mkdir -p "$SANDBOX/presets/b"
    printf '# title: A\n# shows: x\n-m bars\n' | tee "$SANDBOX/presets/a.preset" "$SANDBOX/presets/c.preset" \
        "$SANDBOX/presets/d.preset" "$SANDBOX/presets/b/preset" > /dev/null
    ln -s /nonexistent "$SANDBOX/presets/b/broken.glsl"
    GLAVA_GALLERY_DIR=$SANDBOX/presets GALLERY_DEMO_SECONDS=200 demo '
        is "\"preset\": \"a\""; is "\"starting\": false"
        rm '"$SANDBOX"'/presets/c.preset
        key l; is "\"preset\": \"d\""; is "\"starting\": false"
        grep -q "cannot run it" '"$GALLERY_STATE"'/failed.b || { echo "b did not fail"; exit 1; }
        kids=$(pgrep -P $pid); [ -n "$kids" ] || { echo "no children"; exit 1; }
        kill -9 $pid
        for _ in {1..50}; do alive=; for k in $kids; do
            [[ $(ps -o stat= -p $k) == [!Z]* ]] && alive+=" $k"; done; [ -z "$alive" ] && break; sleep 0.1; done
        [ -z "$alive" ] || { echo "still there: $(ps -o pid,args -p ${alive# })"; kill $alive; exit 1; }
        '"$EX"'/gallery.sh --close-all
        exit 0'
    run compgen -G "$GALLERY_STATE/demo.*"
    [ "$output" = "$GALLERY_STATE/demo.log" ] || [ -z "$output" ] || { echo "$output"; return 1; }
}

@test "glava-gallery --help: its layout, its width, the same three ways, fast" {
    local start=$EPOCHREALTIME help
    help=$("$EX/gallery.sh" --help)
    (( ${EPOCHREALTIME/./} - ${start/./} < 2000000 )) || { echo "slow"; return 1; }
    [[ ${help%%$'\n'*} == "glava-gallery - "* ]]
    [ "$(grep -E '^[A-Z]' <<< "$help" | tr '\n' ' ')" = "Usage: Description: Commands: Arguments: Switches: Environment: Files: Examples: See also: " ] \
        || { grep -E '^[A-Z]' <<< "$help"; return 1; }
    [ "$("$EX/gallery.sh" -h)" = "$help" ]
    [ "$("$EX/gallery.sh" help)" = "$help" ]
    # colors never shift a column
    [ "$(CLICOLOR_FORCE=1 "$EX/gallery.sh" --help | sed 's/\x1b\[[0-9]*m//g')" = "$help" ]
    local w
    for w in 60 80 200; do
        run awk -v w="$(( w > 100 ? 100 : w ))" 'NR > 1 && length > w' <(FZF_PREVIEW_COLUMNS=$w "$EX/gallery.sh" --help)
        [ -z "$output" ] || { echo "wider than $w: $output"; return 1; }
    done
    run "$EX/gallery.sh" --bogus
    [ "$status" -eq 2 ]
    [[ $output == *"unknown argument --bogus"* ]]
}

@test "glava-gallery: the script takes every switch and command its help, man page and completions name" {
    local names n man
    names=$("$EX/gallery.sh" --help | awk '/^[A-Z]/ { s = $1 } (s == "Switches:" || s == "Commands:") && /^  [^ ]/ { print ($1 == "-h,") ? $2 : $1 }' | sed -E 's/=[A-Z]+$/=/')
    [ "$(wc -l <<< "$names")" -eq 19 ] || { echo "$names"; return 1; }
    man=$("$EX/gallery.sh" manpage)
    "$EX/gallery.sh" completion zsh > "$SANDBOX/_glava-gallery"
    "$EX/gallery.sh" completion bash > "$SANDBOX/complete.bash"
    for n in $names; do
        grep -qE "^    ([^ ]*\|)?$n[*]?(\|[^ ]*)?\)" "$EX/gallery.sh" || { echo "gallery.sh does not take $n"; return 1; }
        grep -qF -- "${n//-/\\-}" <<< "$man" || { echo "$n is not in the man page"; return 1; }
        grep -qF -- "'$n:" "$SANDBOX/_glava-gallery" || { echo "$n is not in the zsh completion"; return 1; }
        grep -qwF -- "$n" "$SANDBOX/complete.bash" || { echo "$n is not in the bash completion"; return 1; }
    done
    run groff -man -ww -z <(printf '%s\n' "$man")
    [ "$status" -eq 0 ]
    [ -z "$output" ] || { echo "$output"; return 1; }
    # what bash offers
    run bash --norc -c 'source "$1"; COMP_WORDS=("$2" --demo bars-b) COMP_CWORD=2; _glava_gallery; echo "${COMPREPLY[*]}"
        COMP_WORDS=("$2" completion "") COMP_CWORD=2; _glava_gallery; echo "${COMPREPLY[*]}"' _ "$SANDBOX/complete.bash" "$EX/gallery.sh"
    [[ ${lines[0]} == *"bars-bass"* ]] || { echo "$output"; return 1; }
    [ "${lines[1]}" = "zsh bash" ] || { echo "$output"; return 1; }
}

@test "glava-gallery: zsh completes its switches, shells and presets" {
    command -v zsh > /dev/null || skip "zsh not installed"
    mkdir "$SANDBOX/zc"
    "$EX/gallery.sh" completion zsh > "$SANDBOX/zc/_glava-gallery"
    ln -s "$EX/gallery.sh" "$SANDBOX/fake/glava-gallery"
    run timeout 90 zsh -f "$SRCDIR/tests/zsh_complete.zsh" "$SANDBOX/zc" "glava-gallery --"
    [[ $output == *"--demo"* && $output == *"--check"* ]] || { echo "$output"; return 1; }
    run timeout 90 zsh -f "$SRCDIR/tests/zsh_complete.zsh" "$SANDBOX/zc" "glava-gallery completion "
    [[ $output == *zsh*bash* || $output == *bash*zsh* ]] || { echo "$output"; return 1; }
    run timeout 90 zsh -f "$SRCDIR/tests/zsh_complete.zsh" "$SANDBOX/zc" "glava-gallery --demo bars-b"
    [[ $output == *"bars-bass"* ]] || { echo "$output"; return 1; }
}

@test "glava-gallery says when fzf is missing or too old" {
    printf '#!/bin/sh\necho "0.38.0 (abc)"\n' > "$SANDBOX/fake/fzf"
    chmod +x "$SANDBOX/fake/fzf"
    run "$EX/gallery.sh"
    [ "$status" -eq 1 ]
    [[ $output == *"needs fzf 0.40 or later, this is 0.38.0"* ]] || { echo "$output"; return 1; }
}

@test "gallery web: a clip is named for its preset, style, shaders and renderer, and deleted a week after its last use" {
    cp -r "$SRCDIR/shaders/glava" "$SANDBOX/shaders-changed"
    export EX GLAVA_SHADERS=$SANDBOX/shaders-changed XDG_CACHE_HOME=$SANDBOX/cache XDG_STATE_HOME=$SANDBOX/state
    run python3 - <<'PY'
import os, sys, time
sys.path.insert(0, os.environ["EX"])
import gallery_web as w
g = w.data.Gallery()
top = w.Path(os.environ["GLAVA_SHADERS"])


def names():
    c = w.Clips()
    return [c.file(g, *p).name for p in (("bars", "own"), ("bars", "fire"), ("wave", "own"))]


def check(ok, *said):
    if not ok:
        sys.exit(" ".join(map(str, said)))


first = names()
check(len(set(first)) == 3, "two clips have one name", first)
os.environ["GLAVA"] = "/bin/true"  # another build of the same source
check(names() == first, "the glava that runs changes the names")
with open(top / "bars/1.frag", "a") as f:
    f.write("// changed\n")
now = names()
check(now[0] != first[0] and now[1] != first[1] and now[2] == first[2], "a shader of bars:", first, now)
with open(top / "util/smooth.glsl", "a") as f:
    f.write("// changed\n")
check(names()[2] != first[2], "a shared shader changes nothing")
w.renderer = lambda: "another"
check(names()[2] != now[2], "the renderer changes nothing")

c = w.Clips()
c.dir.mkdir(parents=True)
used, unused, recent, part, other = (c.dir / n for n in (c.file(g, "bars", "fire").name, "0" * 24 + ".webm", "1" * 24 + ".webm",
                                                         "2" * 24 + ".part1", "notes.webm"))
for f in (used, unused, recent, part, other):
    f.write_text("x")
    if f != recent:
        os.utime(f, (time.time() - 8 * 86400,) * 2)
check(c.tidy(g) == 2, "deleted another number")
index = c.dir / "index.json"
check(sorted(c.dir.iterdir()) == sorted((used, recent, other, index)), list(c.dir.iterdir()))
check(time.time() - used.stat().st_mtime < 60, "its use is not noted")

# the index for other programs names it, with what --bench measured, and then the next one recorded
costs = w.bench.store()
costs.parent.mkdir(parents=True)
costs.write_text('{"presets": {"bars": {"frame_ms": 0.5, "cpu_ms": 1.5, "memory": 90, "runs": 3}}}')
c.tidy(g)
c.write_index(g, {("wave", "own"): "3" * 24 + ".webm"})
got = w.json.loads(index.read_text())
# (another preset that looks the same in that style has the same clip)
check(got["format"] == 1 and got["presets"]["bars"] == {"title": g.presets["bars"].title, "module": "bars",
      "clips": {"fire": used.name}, "cost": {"frame_ms": 0.5, "cpu_ms": 1.5, "memory": 90}}, got)
check(got["presets"]["wave"] == {"title": g.presets["wave"].title, "module": "wave", "clips": {"own": "3" * 24 + ".webm"},
      "cost": None}, got)
PY
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}
