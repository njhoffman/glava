# bash completion for glava (printed by `glava --completion=bash`)
#
# Modules, requests, backends, GLSL types and entry files come from
# `glava --list=KIND`, so they follow the installed and user shaders.

_glava_list() {
    "${COMP_WORDS[0]:-glava}" --list="$1" 2>/dev/null | cut -f1
}

_glava_request_values() {
    # $1: request name; print candidate first arguments
    local name choices
    case $1 in
        mod) _glava_list modules; return ;;
        setsource)
            echo auto
            command -v pactl >/dev/null && pactl list short sources 2>/dev/null | cut -f2
            return ;;
    esac
    while IFS=$'\t' read -r name _ choices _; do
        if [[ $name == "$1" ]]; then
            # choices is a space-separated list: split it on purpose
            # shellcheck disable=SC2086
            [[ -n $choices ]] && printf '%s\n' $choices
            return
        fi
    done < <("${COMP_WORDS[0]:-glava}" --list=requests 2>/dev/null)
}

# words, cword and split belong to _init_completion's interface
# shellcheck disable=SC2034
_glava() {
    local cur prev words cword split
    _init_completion -s -n : 2>/dev/null || {
        cur=${COMP_WORDS[COMP_CWORD]}
        prev=${COMP_WORDS[COMP_CWORD-1]}
        split=false
        if [[ $cur == --*=* ]]; then
            prev=${cur%%=*}; cur=${cur#*=}; split=true
        fi
    }

    case $prev in
        -m|--force-mod)
            mapfile -t COMPREPLY < <(compgen -W "$(_glava_list modules)" -- "$cur"); return ;;
        -b|--backend)
            mapfile -t COMPREPLY < <(compgen -W "$(_glava_list backends)" -- "$cur"); return ;;
        -a|--audio)
            mapfile -t COMPREPLY < <(compgen -W "$(_glava_list audio)" -- "$cur"); return ;;
        -s|--source)
            local sources="auto"
            command -v pactl >/dev/null && sources+=" $(pactl list short sources 2>/dev/null | cut -f2)"
            mapfile -t COMPREPLY < <(compgen -W "$sources" -- "$cur")
            mapfile -t -O "${#COMPREPLY[@]}" COMPREPLY < <(compgen -f -- "$cur")
            return ;;
        -D|--define)
            COMPREPLY=(); return ;;
        --config-dir)
            mapfile -t COMPREPLY < <(compgen -d -- "$cur"); return ;;
        -e|--entry)
            mapfile -t COMPREPLY < <(compgen -W "$(_glava_list entries)" -- "$cur")
            mapfile -t -O "${#COMPREPLY[@]}" COMPREPLY < <(compgen -f -X '!*.glsl' -- "$cur")
            return ;;
        --color)
            mapfile -t COMPREPLY < <(compgen -W "auto always never" -- "$cur"); return ;;
        --list)
            mapfile -t COMPREPLY < <(compgen -W "modules requests backends audio types entries options" -- "$cur"); return ;;
        --completion)
            mapfile -t COMPREPLY < <(compgen -W "zsh bash fish" -- "$cur"); return ;;
        --pipe|--stdin)
            if [[ $cur == *:* ]]; then
                local bind=${cur%%:*}
                mapfile -t COMPREPLY < <(compgen -P "$bind:" -W "$(_glava_list types)" -- "${cur#*:}")
            elif [[ $prev == --stdin ]]; then
                mapfile -t COMPREPLY < <(compgen -W "$(_glava_list types)" -- "$cur")
            fi
            return ;;
        -r|--request)
            # One argument, 'NAME VALUE...': quote it to complete the value
            local req=${cur#[\"\']}
            if [[ $req == *' '* ]]; then
                local name=${req%% *} q=${cur:0:1}
                [[ $q == [\"\'] ]] || q=''
                mapfile -t COMPREPLY < <(compgen -P "$q$name " -W "$(_glava_request_values "$name")" -- "${req#* }")
            else
                mapfile -t COMPREPLY < <(compgen -W "$(_glava_list requests)" -- "$req")
                compopt -o nospace 2>/dev/null
                COMPREPLY=("${COMPREPLY[@]/%/ }")
            fi
            return ;;
    esac

    if [[ $cur == -* ]]; then
        local opts
        opts=$("${COMP_WORDS[0]:-glava}" --list=options 2>/dev/null | cut -f1,2 | tr '\t' '\n')
        [[ -n $opts ]] || opts="--help --version --verbose --desktop --request --force-mod --entry --backend --audio --source --pipe --stdin --copy-config --color --list --completion --check --print-window --define --config-dir"
        mapfile -t COMPREPLY < <(compgen -W "$opts" -- "$cur")
        # options with a required argument take it after '='
        if [[ ${#COMPREPLY[@]} -eq 1 && ${COMPREPLY[0]} == --@(request|force-mod|entry|backend|audio|source|color|list|completion) ]]; then
            COMPREPLY=("${COMPREPLY[0]}=")
            compopt -o nospace 2>/dev/null
        fi
    fi
}

complete -F _glava glava
