# bash completion for glava (printed by `glava completion bash` or `glava --completion=bash`)
#
# Modules, requests, backends, GLSL types and entry files come from
# `glava --list=KIND`, so they follow the installed and user shaders.

# The glava on the command line, run with the arguments given
_glava_run() {
    local cmd=${COMP_WORDS[0]:-glava}
    # shellcheck disable=SC2088 # the word as typed: bash has not expanded its ~ yet
    [[ $cmd == '~/'* ]] && cmd=$HOME/${cmd:2}
    "$cmd" "$@" 2>/dev/null
}

_glava_list() {
    _glava_run --list="$1" | cut -f1
}

# _glava_words CUR [PREFIX [SUFFIX [QUOTED]]]: COMPREPLY becomes the lines of stdin that start with CUR. Names of
# modules, files and audio sources are data: compgen -W would expand them, and so run a $(command) in one. They are
# quoted for the command line; inside quotes already (QUOTED), a name with special characters is left out.
_glava_words() {
    local cur=$1 prefix=${2:-} suffix=${3:-} quoted=${4:-} word
    COMPREPLY=()
    while IFS= read -r word; do
        [[ -n $word && $word == "$cur"* ]] || continue
        if [[ -n $quoted ]]; then
            [[ $word == *[\$\`\"\'\\]* ]] && continue
        elif [[ $word == *[!A-Za-z0-9_.:,/@%+=-]* ]]; then
            printf -v word '%q' "$word"
        fi
        COMPREPLY+=("$prefix$word$suffix")
    done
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
    done < <(_glava_run --list=requests)
}

# The module the command line names (-m NAME, -mNAME, --force-mod[=]NAME), for --list=defines; empty: bars
_glava_module() {
    local i w
    for ((i = 1; i < ${#COMP_WORDS[@]}; i++)); do
        w=${COMP_WORDS[i]}
        case $w in
            -m|--force-mod)
                # readline splits --force-mod=NAME at the =
                [[ ${COMP_WORDS[i+1]:-} == = ]] && i=$((i + 1))
                printf '%s' "${COMP_WORDS[i+1]:-}"; return ;;
            --force-mod=*) printf '%s' "${w#--force-mod=}"; return ;;
            -m?*) printf '%s' "${w#-m}"; return ;;
        esac
    done
}

# True when the line before the cursor has the command $1 (help, completion) as a word of its own, not as the value
# of a switch that takes one (-m help)
_glava_is_command() {
    local i
    for ((i = 1; i < COMP_CWORD; i++)); do
        if [[ ${COMP_WORDS[i]} == "$1" ]]; then
            case ${COMP_WORDS[i-1]} in
                -[rmebasD]|--request|--force-mod|--entry|--backend|--audio|--source|--define|--color|--list|--completion|--config-dir|--status-fd|--monitor) ;;
                *) return 0 ;;
            esac
        fi
    done
    return 1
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
        elif [[ $cur == = && $prev == --* ]]; then
            cur=''; split=true # readline splits --color=VALUE at the =
        elif [[ $prev == = && $COMP_CWORD -ge 2 && ${COMP_WORDS[COMP_CWORD-2]} == --* ]]; then
            prev=${COMP_WORDS[COMP_CWORD-2]}; split=true
        fi
    }

    case $prev in
        -m|--force-mod)
            _glava_words "$cur" < <(_glava_list modules); return ;;
        -b|--backend)
            _glava_words "$cur" < <(_glava_list backends); return ;;
        -a|--audio)
            _glava_words "$cur" < <(_glava_list audio); return ;;
        -s|--source)
            _glava_words "$cur" < <(_glava_request_values setsource)
            mapfile -t -O "${#COMPREPLY[@]}" COMPREPLY < <(compgen -f -- "$cur")
            return ;;
        -D|--define)
            # NAME= of the module's settings; the value is the user's
            [[ $cur == *=* ]] && { COMPREPLY=(); return; }
            local module
            module=$(_glava_module)
            _glava_words "$cur" '' = < <(_glava_run --list=defines ${module:+-m "$module"} | cut -f1)
            compopt -o nospace 2>/dev/null
            return ;;
        --config-dir)
            mapfile -t COMPREPLY < <(compgen -d -- "$cur"); return ;;
        -e|--entry)
            _glava_words "$cur" < <(_glava_list entries)
            mapfile -t -O "${#COMPREPLY[@]}" COMPREPLY < <(compgen -f -X '!*.glsl' -- "$cur")
            return ;;
        --color)
            mapfile -t COMPREPLY < <(compgen -W "auto always never" -- "$cur"); return ;;
        --monitor)
            _glava_words "$cur" < <(_glava_request_values setmonitor); return ;;
        --list)
            mapfile -t COMPREPLY < <(compgen -W "modules requests backends audio types entries options defines monitors topics values" -- "$cur"); return ;;
        help)
            # glava help TOPIC: the topics glava lists (module settings and entry files are not among them)
            _glava_is_command help || return
            _glava_words "$cur" < <(_glava_list topics); return ;;
        completion)
            _glava_is_command completion || return
            mapfile -t COMPREPLY < <(compgen -W "zsh bash fish" -- "$cur"); return ;;
        --completion)
            mapfile -t COMPREPLY < <(compgen -W "zsh bash fish" -- "$cur"); return ;;
        --pipe|--stdin)
            if [[ $cur == *:* ]]; then
                local bind=${cur%%:*}
                _glava_words "${cur#*:}" "$bind:" < <(_glava_list types)
            elif [[ $prev == --stdin && $split == true ]]; then
                # --stdin=TYPE: its argument is optional, so getopt takes it attached only, never as the next word
                _glava_words "$cur" < <(_glava_list types)
            fi
            return ;;
        -r|--request)
            # One argument, 'NAME VALUE...': quote it to complete the value
            local req=${cur#[\"\']}
            if [[ $req == *' '* ]]; then
                local name=${req%% *} q=${cur:0:1}
                [[ $q == [\"\'] ]] || q=''
                _glava_words "${req#* }" "$q$name " '' "$q" < <(_glava_request_values "$name")
            else
                _glava_words "$req" < <(_glava_list requests)
                compopt -o nospace 2>/dev/null
                COMPREPLY=("${COMPREPLY[@]/%/ }")
            fi
            return ;;
    esac

    # glava's commands, as the first word that is not a switch or a switch's value
    if [[ $cur != -* ]] && ! _glava_is_command help && ! _glava_is_command completion; then
        mapfile -t COMPREPLY < <(compgen -W "help completion" -- "$cur")
        return
    fi

    if [[ $cur == -* ]]; then
        local opts
        opts=$(_glava_run --list=options | cut -f1,2 | tr '\t' '\n')
        [[ -n $opts ]] || opts="--help --version --verbose --desktop --request --force-mod --entry --backend --audio --source --pipe --stdin --copy-config --color --list --completion --check --strict --watch --print-window --define --config-dir --status-fd --monitor"
        mapfile -t COMPREPLY < <(compgen -W "$opts" -- "$cur")
        # options with a required argument take it after '='
        if [[ ${#COMPREPLY[@]} -eq 1 && ${COMPREPLY[0]} == --@(request|force-mod|entry|backend|audio|source|color|list|completion|status-fd|monitor|define|config-dir) ]]; then
            COMPREPLY=("${COMPREPLY[0]}=")
            compopt -o nospace 2>/dev/null
        fi
    fi
}

complete -F _glava glava
