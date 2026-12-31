#!/usr/bin/env bats
# help-format v1: glava --help, glava COMMAND --help, glava help TOPIC, and the completion data behind them
# (--list=topics, --list=values, the switch descriptions in the completion scripts, the man page)

load helpers

setup()    { glava_setup; }
teardown() { glava_teardown; }

ESC=$'\033'
COMPDIR=${SRCDIR:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)}/completions

# help_layout NAME: check the page in $output against the layout. Line 1 is "NAME - summary" (at most 70
# characters, no final period); headings at column 0 end in ':', are known, in order, each after a blank line,
# with Usage first; every other line is indented 2 (the top-level help's last line, "Run glava ...", excepted);
# Examples has 1 to 5 commands at indent 2 that start with "glava ", each with its explanation at indent 6.
help_layout() {
    awk -v name="$1" '
        function fail(msg) { print "line " NR ": " msg ": " $0; bad = 1 }
        BEGIN {
            n = 0
            order[++n] = "Usage"; order[++n] = "Description"; order[++n] = "Commands"; order[++n] = "Arguments"
            order[++n] = "Switches"; order[++n] = "Environment"; order[++n] = "Files"; order[++n] = "Examples"
            order[++n] = "See also"
            last = 0
        }
        NR == 1 {
            p = name " - "
            if (index($0, p) != 1) fail("line 1 is not \"" p "summary\"")
            s = substr($0, length(p) + 1)
            if (length(s) > 70) fail("summary longer than 70")
            if (s ~ /\.$/) fail("summary ends in a period")
            next
        }
        /^[^ ].*:$/ {
            h = substr($0, 1, length($0) - 1); at = 0
            for (i = 1; i <= n; i++) if (order[i] == h) at = i
            if (!at) fail("unknown heading")
            else if (at <= last) fail("heading out of order")
            last = at
            if (prev != "") fail("no blank line before the heading")
            if (NR == 3 && h != "Usage") fail("Usage is not first")
            sec = h; seen[h] = 1; prev = $0; next
        }
        /^$/ { prev = ""; next }
        /^Run glava / && name == "glava" { prev = $0; next }
        !/^  / { fail("not indented 2") }
        sec == "Examples" && /^  [^ ]/ {
            ex++
            if ($0 !~ /^  glava /) fail("example does not start with glava")
            want_what = 1; prev = $0; next
        }
        sec == "Examples" && /^      [^ ]/ { if (want_what) whats++; want_what = 0; prev = $0; next }
        sec == "Examples" && want_what { fail("example without its explanation at indent 6") }
        { prev = $0 }
        END {
            if (!seen["Usage"]) { print "no Usage section"; bad = 1 }
            if (seen["Examples"] && (ex < 1 || ex > 5)) { print ex " examples (1 to 5)"; bad = 1 }
            if (ex != whats) { print ex " examples, " whats " explanations"; bad = 1 }
            exit bad
        }' <<< "$output"
}

@test "--help follows help-format v1, with 2 to 5 examples" {
    run "$GLAVA" --help
    [ "$status" -eq 0 ]
    help_layout glava || { echo "$output"; return 1; }
    local ex
    ex=$(sed -n '/^Examples:/,/^$/p' <<< "$output" | grep -c '^  glava ')
    (( ex >= 2 && ex <= 5 )) || { echo "$ex examples"; return 1; }
    [[ $(tail -1 <<< "$output") == "Run glava SUB --help or glava help TOPIC for details." ]]
}

@test "every command: SUB --help, SUB -h and help SUB print the same page, in the layout" {
    local cmds
    cmds=$("$GLAVA" --help | sed -n '/^Commands:/,/^$/p' | awk 'NR > 1 && NF { print $1 }')
    [ -n "$cmds" ]
    for c in $cmds; do
        run "$GLAVA" "$c" --help
        [ "$status" -eq 0 ] || { echo "$c --help: $status"; return 1; }
        local page=$output
        help_layout "glava $c" || { echo "$output"; return 1; }
        [[ $output == *$'\nSwitches:\n'*"  Global switches: glava --help"* ]] || { echo "$c: no Global switches line"; return 1; }
        run "$GLAVA" "$c" -h
        [ "$output" = "$page" ] || { echo "$c -h differs"; return 1; }
        run "$GLAVA" help "$c"
        [ "$output" = "$page" ] || { echo "help $c differs"; return 1; }
        local ex
        ex=$(sed -n '/^Examples:/,/^$/p' <<< "$page" | grep -c '^  glava ')
        (( ex >= 2 && ex <= 5 )) || { echo "$c: $ex examples"; return 1; }
    done
}

@test "the top-level Commands list each command's line-1 summary" {
    run "$GLAVA" --help
    local line name summary
    while read -r line; do
        name=${line%% *}
        summary=$(sed 's/^[^ ]* *//' <<< "$line")
        [[ $("$GLAVA" "$name" --help | head -1) == "glava $name - $summary" ]] || { echo "$name: $summary"; return 1; }
    done < <(sed -n '/^Commands:/,/^$/p' <<< "$output" | sed '1d;/^$/d')
}

@test "help without a topic is --help; an unknown topic or command fails on stderr" {
    run "$GLAVA" help
    [ "$status" -eq 0 ]
    local page=$output
    run "$GLAVA" --help
    [ "$output" = "$page" ]
    run bash -c "'$GLAVA' help nosuchtopic 2>/dev/null"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    run bash -c "'$GLAVA' help nosuchtopic 2>&1 >/dev/null"
    [[ $output == *'no help topic "nosuchtopic"'* ]] || { echo "$output"; return 1; }
    run bash -c "'$GLAVA' nosuchcommand 2>/dev/null"
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    run "$GLAVA" completion
    [ "$status" -eq 2 ]
    [[ $output == *"needs a shell"* ]]
    run "$GLAVA" help bars extra
    [ "$status" -eq 2 ]
}

@test "completion SHELL prints the same script as --completion=SHELL" {
    for sh in zsh bash fish; do
        cmp <("$GLAVA" completion "$sh") <("$GLAVA" --completion="$sh") || { echo "$sh differs"; return 1; }
    done
    run "$GLAVA" completion tcsh
    [ "$status" -eq 2 ]
}

@test "every topic glava --list=topics names has a page whose line 1 is its summary" {
    local word summary n=0
    while IFS=$'\t' read -r word summary; do
        [ -n "$summary" ] || { echo "$word: no summary"; return 1; }
        (( ${#summary} <= 70 )) || { echo "$word: summary over 70: $summary"; return 1; }
        run "$GLAVA" help "$word"
        [ "$status" -eq 0 ] || { echo "help $word: $status $output"; return 1; }
        [[ $(head -1 <<< "$output") == "glava $word - $summary" ]] || { echo "$word: $(head -1 <<< "$output")"; return 1; }
        help_layout "glava $word" || { echo "$output"; return 1; }
        n=$((n + 1))
    done < <("$GLAVA" --list=topics)
    (( n > 50 )) || { echo "only $n topics"; return 1; }
}

@test "topic pages have Usage, Description and Examples, with at least two examples" {
    for t in bars setopacity setgeometry native none true modules glx pulseaudio vec4 zsh always uniform; do
        run "$GLAVA" help "$t"
        [ "$status" -eq 0 ] || { echo "$t: $status"; return 1; }
        for s in Usage: Description: Examples:; do
            grep -qx "$s" <<< "$output" || { echo "$t: no $s"; echo "$output"; return 1; }
        done
        local ex
        ex=$(sed -n '/^Examples:/,/^$/p' <<< "$output" | grep -c '^  glava ')
        (( ex >= 2 && ex <= 5 )) || { echo "$t: $ex examples"; echo "$output"; return 1; }
    done
}

@test "every value in --list=values has a summary and a page" {
    local owner word summary
    while IFS=$'\t' read -r owner word summary; do
        [ -n "$summary" ] || { echo "$owner $word: no summary"; return 1; }
        (( ${#summary} <= 70 )) || { echo "$owner $word: summary over 70"; return 1; }
    done < <("$GLAVA" --list=values)
    for word in $("$GLAVA" --list=values | cut -f2 | sort -u); do
        "$GLAVA" help "$word" > /dev/null || { echo "no page for $word"; return 1; }
    done
}

@test "--list=values covers every request's fixed values, and only those" {
    local name args choices desc v values
    values=$("$GLAVA" --list=values)
    while IFS='|' read -r name args choices desc; do  # not tab: read merges empty tab-separated fields
        for v in $choices; do
            awk -F'\t' -v o="$name" -v w="$v" '$1 == o && $2 == w { f = 1 } END { exit !f }' <<< "$values" \
                || { echo "$name $v: no row"; return 1; }
        done
    done < <("$GLAVA" --list=requests | tr '\t' '|')
    local owner word
    while IFS=$'\t' read -r owner word _; do
        [[ $owner == -* || $owner == mod ]] && continue
        choices=$("$GLAVA" --list=requests | awk -F'\t' -v n="$owner" '$1 == n { print $3 }')
        [[ " $choices " == *" $word "* ]] || { echo "$owner $word is not one of its values ($choices)"; return 1; }
    done < <("$GLAVA" --list=values)
}

@test "--list=values has this build's backends, the GLSL types, the --list kinds and the modules" {
    local values
    values=$("$GLAVA" --list=values)
    for b in $("$GLAVA" --list=backends | cut -f1); do
        grep -q "^--backend"$'\t'"$b"$'\t' <<< "$values" || { echo "backend $b"; return 1; }
    done
    for a in $("$GLAVA" --list=audio | cut -f1); do
        grep -q "^--audio"$'\t'"$a"$'\t' <<< "$values" || { echo "audio $a"; return 1; }
    done
    for t in $("$GLAVA" --list=types); do
        grep -q "^--pipe"$'\t'"$t"$'\t' <<< "$values" || { echo "type $t"; return 1; }
    done
    # the kinds as glava names them (its error for an unknown kind lists them all)
    local kinds
    kinds=$("$GLAVA" --list=nosuch 2>&1 | sed -n 's/.*(\(.*\)).*/\1/p' | tr -d ',')
    for k in $kinds; do
        grep -q "^--list"$'\t'"$k"$'\t' <<< "$values" || { echo "kind $k"; return 1; }
    done
    make_user_module mymod
    values=$("$GLAVA" --list=values)
    grep -q "^--force-mod"$'\t'"mymod"$'\t'"A module in the user shader directory" <<< "$values" || { echo "$values"; return 1; }
    grep -q "^mod"$'\t'"mymod"$'\t' <<< "$values"
}

@test "module settings and entry files have pages: glava help NAME, glava help FILE" {
    make_user_module mymod
    make_user_settings mymod
    run "$GLAVA" help WIDTH
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [[ $(head -1 <<< "$output") == "glava WIDTH - Bar width in pixels" ]] || { echo "$output"; return 1; }
    [[ $output == *"mymod (PX(5))"* ]] || { echo "$output"; return 1; }
    [[ $output == *"  glava -m mymod -D 'WIDTH=PX(5)'"* ]] || { echo "$output"; return 1; }
    help_layout "glava WIDTH" || { echo "$output"; return 1; }
    local entry
    entry=$("$GLAVA" --list=entries | head -1 | cut -f1)
    [ -n "$entry" ] || skip "no entry files in this sandbox"
    run "$GLAVA" help "$entry"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    help_layout "glava $entry" || { echo "$output"; return 1; }
}

@test "help wraps to FZF_PREVIEW_COLUMNS, then COLUMNS, at most 100 and 80 by default" {
    local page long
    for w in 50 72; do
        page=$(FZF_PREVIEW_COLUMNS=$w COLUMNS=120 "$GLAVA" --help)
        # line 1, example commands, long file paths, a single long word (an install's shader path) and the last line
        # cannot wrap; everything else does
        long=$(awk -v w="$w" '/^[^ ].*:$/ { sec = $0 } NR > 1 && NF > 1 && !/^Run / && length > w && sec != "Examples:" && sec != "Files:"' <<< "$page")
        [ -z "$long" ] || { echo "width $w: $long"; return 1; }
    done
    page=$(env -u FZF_PREVIEW_COLUMNS COLUMNS=60 "$GLAVA" help setopacity)
    [ -z "$(awk 'NR > 1 && length > 60' <<< "$page")" ]
    page=$(env -u FZF_PREVIEW_COLUMNS COLUMNS=300 "$GLAVA" --help)
    (( $(awk 'NF > 1 { print length }' <<< "$page" | sort -n | tail -1) <= 100 ))
    page=$(env -u FZF_PREVIEW_COLUMNS -u COLUMNS "$GLAVA" --help)
    (( $(awk '/^[^ ].*:$/ { sec = $0 } sec != "Examples:" && NF > 1 { print length }' <<< "$page" | sort -n | tail -1) <= 80 ))
}

@test "CLICOLOR_FORCE colors help, NO_COLOR wins over it, and colors move no column" {
    CLICOLOR_FORCE=1 run "$GLAVA" help bars
    [[ $output == *"$ESC"* ]]
    local colored=$output
    NO_COLOR=1 CLICOLOR_FORCE=1 run "$GLAVA" help bars
    [[ $output != *"$ESC"* ]]
    CLICOLOR_FORCE=0 run "$GLAVA" help bars
    [[ $output != *"$ESC"* ]]
    for args in "--help" "help --help" "completion --help" "help setopacity" "help none"; do
        # shellcheck disable=SC2086
        [ "$(CLICOLOR_FORCE=1 "$GLAVA" $args | sed 's/\x1b\[[0-9;]*m//g')" = "$("$GLAVA" $args)" ] \
            || { echo "$args: colors change the layout"; return 1; }
    done
    [ "$(sed 's/\x1b\[[0-9;]*m//g' <<< "$colored")" = "$("$GLAVA" help bars)" ]
}

@test "help writes nothing and needs no configuration: an unreadable config directory does not break it" {
    local dir=$SANDBOX/broken
    mkdir -p "$dir" && chmod 000 "$dir"
    run "$GLAVA" --config-dir="$dir" --help
    chmod 700 "$dir"
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$dir")" ]
    [ -z "$(ls -A "$SANDBOX/config/glava")" ]
}

@test "help is fast: warn above 300 ms, fail above 2 s" {
    local args start ms
    for args in "--help" "help --help" "completion --help" "help bars" "help setopacity" "help true" "help BLOOM" \
                "--list=topics" "--list=values"; do
        start=$(date +%s%N)
        # shellcheck disable=SC2086
        "$GLAVA" $args > /dev/null || true
        ms=$(( ($(date +%s%N) - start) / 1000000 ))
        (( ms <= 2000 )) || { echo "glava $args took $ms ms"; return 1; }
        (( ms <= 300 )) || echo "# warning: glava $args took $ms ms (over 300)" >&3
    done
}

@test "the completion scripts describe every switch with the help's description" {
    local zsh fish name short arg desc
    zsh=$(< "$COMPDIR/_glava")
    fish=$(< "$COMPDIR/glava.fish")
    while IFS='|' read -r name short arg desc; do  # not tab: read merges empty tab-separated fields
        [[ $zsh == *"[$desc]"* ]] || { echo "zsh: $name lacks [$desc]"; return 1; }
        [[ $fish == *"-d '$desc'"* || $fish == *"-d \"$desc\""* ]] || { echo "fish: $name lacks -d '$desc'"; return 1; }
        # the help's Switches entry has the same text (its first words, before any wrap)
        FZF_PREVIEW_COLUMNS=100 "$GLAVA" --help | grep -q -- "  ${desc%% (*}" || { echo "help: $name lacks $desc"; return 1; }
    done < <("$GLAVA" --list=options | tr '\t' '|')
}

@test "the completion scripts offer the commands with the help's summaries" {
    local zsh fish name summary
    zsh=$(< "$COMPDIR/_glava")
    fish=$(< "$COMPDIR/glava.fish")
    while read -r name summary; do
        [[ $zsh == *"'$name:$summary'"* ]] || { echo "zsh: $name:$summary"; return 1; }
        [[ $fish == *"-a $name"*"-d '$summary'"* ]] || { echo "fish: $name"; return 1; }
        grep -q "help completion" "$COMPDIR/glava.bash" || { echo "bash: commands"; return 1; }
    done < <("$GLAVA" --help | sed -n '/^Commands:/,/^$/p' | sed '1d;/^$/d' | sed 's/^  //; s/  */ /')
}

@test "the man page documents the commands, the help topics and CLICOLOR_FORCE" {
    command -v groff >/dev/null || skip "groff not installed"
    local text
    text=$(groff -man -Tutf8 -P -cbou "$SRCDIR/docs/glava.1" 2>/dev/null | sed 's/\xe2\x80\x90/-/g; s/\xe2\x88\x92/-/g')
    for c in $("$GLAVA" --help | sed -n '/^Commands:/,/^$/p' | awk 'NR > 1 && NF { print $1 }'); do
        [[ $text == *"glava $c"* ]] || { echo "glava $c missing"; return 1; }
    done
    for w in COMMANDS CLICOLOR_FORCE FZF_PREVIEW_COLUMNS "--list=topics"; do
        [[ $text == *"$w"* ]] || { echo "$w missing"; return 1; }
    done
}

# zsh: values with their summaries, commands and switches in groups of their own

zsh_groups() {
    ZCOMP_GROUPS=1 timeout 90 zsh -f "$SRCDIR/tests/zsh_complete.zsh" "$COMPDIR" "$1"
}

@test "zsh: commands, switches and values come in groups of their own" {
    run zsh_groups "glava "
    assert_line_in_output $'commands\thelp'
    assert_line_in_output $'commands\tcompletion'
    run zsh_groups "glava --"
    assert_line_in_output $'options\t--help'
    [[ $output != *$'commands\t'* ]] || { echo "$output"; return 1; }
    run zsh_groups "glava --color="
    assert_line_in_output $'colors\talways'
    run zsh_groups "glava completion "
    assert_line_in_output $'shells\tzsh'
    assert_line_in_output $'shells\tbash'
}

@test "zsh: help completes the topics, -a and -r values come from --list=values" {
    run zsh_groups "glava help setop"
    assert_line_in_output $'topics\tsetopacity'
    run zsh_groups "glava -a "
    assert_line_in_output $'audio\tpulseaudio'
    run zsh_groups "glava -r 'setchannel "
    assert_line_in_output $'values\tmono'
}

# bash

@test "bash: commands first, then help's topics and completion's shells" {
    run timeout 30 bash --norc --noprofile "$SRCDIR/tests/bash_complete.bash" "$COMPDIR/glava.bash" glava ''
    assert_line_in_output help
    assert_line_in_output completion
    run timeout 30 bash --norc --noprofile "$SRCDIR/tests/bash_complete.bash" "$COMPDIR/glava.bash" glava help setop
    assert_line_in_output setopacity
    run timeout 30 bash --norc --noprofile "$SRCDIR/tests/bash_complete.bash" "$COMPDIR/glava.bash" glava completion ''
    assert_line_in_output zsh
    # a module named help is -m's value, not the command
    run timeout 30 bash --norc --noprofile "$SRCDIR/tests/bash_complete.bash" "$COMPDIR/glava.bash" glava -m help ''
    [[ $output != *setopacity* ]]
}

@test "the smoothing settings have a page each, which names no module of their file" {
    cd "$SRCDIR/glava"
    local s
    for s in SAMPLE_RANGE SAMPLE_SCALE SAMPLE_LOW_HZ SAMPLE_HIGH_HZ SAMPLE_MODE SAMPLE_HYBRID_WEIGHT ROUND_FORMULA; do
        run "$GLAVA" help $s
        [ "$status" -eq 0 ] || { echo "$s: $output"; return 1; }
        [[ $output == *"smooth_parameters.glsl"*"glava -m bars -D $s="* ]] || { echo "$output"; return 1; }
        [[ $output != *"-m smooth_parameters -D"* ]] || { echo "$output"; return 1; }
    done
}
