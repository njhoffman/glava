#!/usr/bin/env bats
# glava --completion and the zsh, bash and fish completion scripts

load helpers

setup()    { glava_setup; }
teardown() { glava_teardown; }

COMPDIR=${SRCDIR:-$(cd "$BATS_TEST_DIRNAME/.." && pwd)}/completions

# Matches zsh offers for a command line, via a zpty (no history written)
zsh_complete() {
    timeout 90 zsh -f "$SRCDIR/tests/zsh_complete.zsh" "$COMPDIR" "$1"
}

bash_complete() {
    timeout 30 bash --norc --noprofile "$SRCDIR/tests/bash_complete.bash" "$COMPDIR/glava.bash" "$@"
}

@test "--completion prints the scripts in completions/ unchanged" {
    run bash -c "'$GLAVA' --completion=zsh | cmp - '$COMPDIR/_glava'"
    [ "$status" -eq 0 ]
    run bash -c "'$GLAVA' --completion=bash | cmp - '$COMPDIR/glava.bash'"
    [ "$status" -eq 0 ]
    run bash -c "'$GLAVA' --completion=fish | cmp - '$COMPDIR/glava.fish'"
    [ "$status" -eq 0 ]
}

@test "--completion rejects unknown shells" {
    run "$GLAVA" --completion=tcsh
    [ "$status" -eq 2 ]
    [[ $output == *'unknown --completion shell "tcsh"'* ]]
}

@test "completion scripts parse" {
    run zsh -n "$COMPDIR/_glava"
    [ "$status" -eq 0 ]
    run bash -n "$COMPDIR/glava.bash"
    [ "$status" -eq 0 ]
    if command -v fish >/dev/null; then
        run fish --no-execute "$COMPDIR/glava.fish"
        [ "$status" -eq 0 ]
    fi
}

# zsh

@test "zsh: -m completes modules, including user modules" {
    make_user_module mymod
    run zsh_complete "glava -m "
    assert_line_in_output mymod
    [ "$STANDALONE" = 1 ] && assert_line_in_output radial
    true
}

@test "zsh: --list= completes the kinds" {
    run zsh_complete "glava --list="
    for k in modules requests backends audio types entries options defines; do
        assert_line_in_output "$k"
    done
}

@test "zsh: -D completes NAME= from -m's module" {
    make_user_module mymod
    make_user_settings mymod
    run zsh_complete "glava -m mymod -D "
    assert_line_in_output WIDTH
    assert_line_in_output PLAIN
}

@test "zsh: -r completes request names" {
    run zsh_complete "glava -r setop"
    [[ $output == *setopacity* ]]
}

@test "zsh: -r completes a request's values" {
    run zsh_complete "glava -r 'setopacity "
    assert_line_in_output native
    assert_line_in_output xroot
    assert_line_in_output none
}

@test "zsh: -r 'mod ' completes modules" {
    make_user_module mymod
    run zsh_complete "glava -r 'mod my"
    assert_line_in_output mymod
}

@test "zsh: --pipe completes GLSL types after BIND:" {
    run zsh_complete "glava --pipe=fg:"
    assert_line_in_output vec4
    assert_line_in_output float
}

@test "zsh: -C, --list and --help leave the options they use" {
    run zsh_complete "glava -C --config-"
    assert_line_in_output --config-dir
    run zsh_complete "glava --list=defines --force-"
    assert_line_in_output --force-mod
    run zsh_complete "glava --help --colo"
    assert_line_in_output --color
}

@test "zsh: --color completes its values" {
    run zsh_complete "glava --color="
    assert_line_in_output auto
    assert_line_in_output never
}

# bash

@test "bash: -m completes modules, including user modules" {
    make_user_module mymod
    run bash_complete glava -m ''
    assert_line_in_output mymod
}

@test "bash: a module's name is data: no command in it runs, and it is quoted" {
    make_user_module "a\$(touch pwned)b"
    run bash_complete glava -m ''
    [ ! -e pwned ]
    assert_line_in_output 'a\$\(touch\ pwned\)b'
    run bash_complete glava -r "'mod a"
    [ ! -e pwned ]
    refute_line_in_output "'mod a\$(touch pwned)b"
}

@test "bash: --force-mod=NAME split at the = by readline, and glava as ~/PATH, still complete" {
    make_user_module mymod
    make_user_settings mymod
    run bash_complete glava --force-mod = mymod -D ''
    assert_line_in_output WIDTH=
    mkdir -p "$SANDBOX/home"
    ln -s "$GLAVA" "$SANDBOX/home/glava"
    # shellcheck disable=SC2088 # the word as typed
    HOME=$SANDBOX/home run bash_complete '~/glava' -m ''
    assert_line_in_output mymod
}

@test "bash: -D completes NAME= from -m's module" {
    make_user_module mymod
    make_user_settings mymod
    run bash_complete glava -m mymod -D ''
    assert_line_in_output WIDTH=
    assert_line_in_output COLOR=
    run bash_complete glava --force-mod=mymod --define ''
    assert_line_in_output GAP=
}

@test "bash: -r completes request names with a trailing space" {
    run bash_complete glava -r setop
    assert_line_in_output "setopacity "
}

@test "bash: -r completes a quoted request's values" {
    run bash_complete glava -r "'setopacity n"
    assert_line_in_output "'setopacity native"
    assert_line_in_output "'setopacity none"
}

@test "bash: -r 'mod ' completes modules" {
    make_user_module mymod
    run bash_complete glava -r "'mod my"
    assert_line_in_output "'mod mymod"
}

@test "bash: --pipe completes GLSL types after BIND:" {
    run bash_complete glava --pipe fg:v
    assert_line_in_output fg:vec4
}

@test "bash: --stdin's type completes only attached (--stdin=TYPE), as glava takes it" {
    run bash_complete glava --stdin ''
    refute_line_in_output vec4
    run bash_complete glava --stdin=v
    assert_line_in_output vec4
}

@test "bash: long options with a required argument get '='" {
    run bash_complete glava --col
    assert_line_in_output --color=
    run bash_complete glava --defi
    assert_line_in_output --define=
    run bash_complete glava --config-d
    assert_line_in_output --config-dir=
}

@test "bash: --monitor completes primary and none" {
    run bash_complete glava --monitor ''
    assert_line_in_output primary
    assert_line_in_output none
}

@test "bash: -a and -b complete this build's backends" {
    run bash_complete glava -a ''
    assert_line_in_output pulseaudio
    assert_line_in_output fifo
}

@test "bash: -s completes auto and file paths" {
    touch "$SANDBOX/my.fifo"
    cd "$SANDBOX"
    run bash_complete glava -s ''
    assert_line_in_output auto
    assert_line_in_output my.fifo
}

# fish

# fish_complete LINE: fish's completions for LINE with the script loaded, the candidate of each line only
fish_complete() {
    fish --no-config -c "source '$COMPDIR/glava.fish'; complete -C \"\$argv[1]\"" "$1" | cut -f1
}

@test "fish: -m and --list complete" {
    command -v fish >/dev/null || skip "fish not installed"
    make_user_module mymod
    run fish_complete 'glava -m '
    assert_line_in_output mymod
    run fish_complete 'glava --list='
    assert_line_in_output --list=requests
}

@test "fish: --stdin offers no type as the next word (glava takes it attached only)" {
    command -v fish >/dev/null || skip "fish not installed"
    run fish_complete 'glava --stdin '
    refute_line_in_output vec4
}

@test "fish: --monitor completes primary and none" {
    command -v fish >/dev/null || skip "fish not installed"
    run fish_complete 'glava --monitor '
    assert_line_in_output primary
    assert_line_in_output none
}

@test "fish: -D completes NAME= from -m's module" {
    command -v fish >/dev/null || skip "fish not installed"
    make_user_module mymod
    make_user_settings mymod
    run fish_complete 'glava -m mymod -D '
    assert_line_in_output WIDTH=
    assert_line_in_output GAP=
}

@test "fish: -r completes request names, a request's values, and modules after mod" {
    command -v fish >/dev/null || skip "fish not installed"
    make_user_module mymod
    run fish_complete "glava -r 'setop"
    [[ $output == *"setopacity "* ]] || { echo "$output"; return 1; }
    run fish_complete "glava -r 'setopacity "
    [[ $output == *"setopacity native"* && $output == *"setopacity xroot"* ]] || { echo "$output"; return 1; }
    run fish_complete "glava -r 'mod my"
    [[ $output == *"mod mymod"* ]] || { echo "$output"; return 1; }
}

@test "fish: --color, -a and --config-dir complete" {
    command -v fish >/dev/null || skip "fish not installed"
    run fish_complete 'glava --color='
    assert_line_in_output --color=auto
    assert_line_in_output --color=never
    run fish_complete 'glava -a '
    assert_line_in_output pulseaudio
    assert_line_in_output fifo
    mkdir -p "$SANDBOX/confdir"
    cd "$SANDBOX"
    run fish_complete 'glava --config-dir=conf'
    [[ $output == *"confdir/"* ]] || { echo "$output"; return 1; }
}

@test "the zsh, fish and bash fallback option lists match the option table, both ways" {
    # read from the scripts, so no shell needs to be installed
    local zsh fish bash_fallback name short missing=() extra=()
    zsh=$(< "$SRCDIR/completions/_glava")
    fish=$(< "$SRCDIR/completions/glava.fish")
    bash_fallback=$(grep -o 'opts="--[^"]*"' "$SRCDIR/completions/glava.bash" | sed 's/^opts="//; s/"$//')
    [ -n "$bash_fallback" ] || { echo "no fallback list in glava.bash"; return 1; }
    while IFS='|' read -r name short _; do  # not tab: read merges empty tab-separated fields
        [[ $zsh == *"$name"[=\[\}]* || $zsh == *"$name,"* ]] || missing+=("zsh $name")
        [[ $fish =~ -l\ ${name#--}[[:space:]] ]] || missing+=("fish $name")
        [[ " $bash_fallback " == *" $name "* ]] || missing+=("bash $name")
        if [[ $short == -? ]]; then
            [[ $zsh == *"{$short"[,+-]* ]] || missing+=("zsh $short")
            [[ $fish =~ -s\ ${short#-}[[:space:]] ]] || missing+=("fish $short")
        fi
    done < <("$GLAVA" --list=options | tr '\t' '|')
    local known
    known=" $("$GLAVA" --list=options | cut -f1 | tr '\n' ' ') "
    for name in $bash_fallback $(grep '^complete -c glava' "$SRCDIR/completions/glava.fish" | grep -o -- ' -l [a-z-]*' | sed 's/^ -l /--/'); do
        [[ $known == *" $name "* ]] || extra+=("$name")
    done
    [ ${#missing[@]} -eq 0 ] || { echo "missing: ${missing[*]}"; return 1; }
    [ ${#extra[@]} -eq 0 ] || { echo "not glava options: ${extra[*]}"; return 1; }
}
