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
        setmonitor) printf '%s\n' primary none; _glava_list monitors; return ;;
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

# The module the command line names (-m NAME, -mNAME, --force-mod[=]NAME), for --list=defines; empty: bars
_glava_module() {
    local i w
    for ((i = 1; i < ${#COMP_WORDS[@]}; i++)); do
        w=${COMP_WORDS[i]}
        case $w in
            -m|--force-mod) printf '%s' "${COMP_WORDS[i+1]}"; return ;;
            --force-mod=*) printf '%s' "${w#--force-mod=}"; return ;;
            -m?*) printf '%s' "${w#-m}"; return ;;
        esac
    done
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
            # NAME= of the module's settings; the value is the user's
            [[ $cur == *=* ]] && { COMPREPLY=(); return; }
            local module
            module=$(_glava_module)
            mapfile -t COMPREPLY < <(compgen -S = -W "$("${COMP_WORDS[0]:-glava}" --list=defines ${module:+-m "$module"} 2>/dev/null | cut -f1)" -- "$cur")
            compopt -o nospace 2>/dev/null
            return ;;
        --config-dir)
            mapfile -t COMPREPLY < <(compgen -d -- "$cur"); return ;;
        -e|--entry)
            mapfile -t COMPREPLY < <(compgen -W "$(_glava_list entries)" -- "$cur")
            mapfile -t -O "${#COMPREPLY[@]}" COMPREPLY < <(compgen -f -X '!*.glsl' -- "$cur")
            return ;;
        --color)
            mapfile -t COMPREPLY < <(compgen -W "auto always never" -- "$cur"); return ;;
        --monitor)
            mapfile -t COMPREPLY < <(compgen -W "primary none $(_glava_list monitors)" -- "$cur"); return ;;
        --list)
            mapfile -t COMPREPLY < <(compgen -W "modules requests backends audio types entries options defines monitors" -- "$cur"); return ;;
        --completion)
            mapfile -t COMPREPLY < <(compgen -W "zsh bash fish" -- "$cur"); return ;;
        --pipe|--stdin)
            if [[ $cur == *:* ]]; then
                local bind=${cur%%:*}
                mapfile -t COMPREPLY < <(compgen -P "$bind:" -W "$(_glava_list types)" -- "${cur#*:}")
            elif [[ $prev == --stdin && $split == true ]]; then
                # --stdin=TYPE: its argument is optional, so getopt takes it attached only, never as the next word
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
        [[ -n $opts ]] || opts="--help --version --verbose --desktop --request --force-mod --entry --backend --audio --source --pipe --stdin --copy-config --color --list --completion --check --strict --print-window --define --config-dir --status-fd --monitor"
        mapfile -t COMPREPLY < <(compgen -W "$opts" -- "$cur")
        # options with a required argument take it after '='
        if [[ ${#COMPREPLY[@]} -eq 1 && ${COMPREPLY[0]} == --@(request|force-mod|entry|backend|audio|source|color|list|completion|status-fd|monitor|define|config-dir) ]]; then
            COMPREPLY=("${COMPREPLY[0]}=")
            compopt -o nospace 2>/dev/null
        fi
    fi
}

complete -F _glava glava
