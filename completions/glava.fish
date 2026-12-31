# fish completion for glava (printed by `glava completion fish` or `glava --completion=fish`)
#
# Modules, requests, backends, GLSL types and entry files come from
# `glava --list=KIND`, so they follow the installed and user shaders.

function __glava_list
    set -l cmd (commandline -opc)[1]
    test -n "$cmd"; or set cmd glava
    $cmd --list=$argv[1] 2>/dev/null
end

# -D NAME=VALUE: the settings of the module the command line names (-m, else bars), as NAME= with their comments
function __glava_defines
    set -l words (commandline -opc)
    set -l cmd $words[1]
    test -n "$cmd"; or set cmd glava
    set -l module
    for i in (seq 2 (count $words))
        switch $words[$i]
            case -m --force-mod
                test $i -lt (count $words); and set module $words[(math $i + 1)]
            case '--force-mod=*'
                set module (string replace -- --force-mod= '' $words[$i])
            case '-m?*'
                set module (string sub -s 3 -- $words[$i])
        end
    end
    if test -n "$module"
        $cmd --list=defines -m $module 2>/dev/null
    else
        $cmd --list=defines 2>/dev/null
    end | while read -l -d \t name value descr
        printf '%s=\t%s\n' $name "$descr"
    end
end

# --request takes 'NAME VALUE...': names first, then the request's values
function __glava_request
    set -l tok (commandline -ct | string replace -r '^--request=' '' | string trim -c '\'"')
    if string match -q '* *' -- $tok
        set -l name (string split -m1 ' ' -- $tok)[1]
        switch $name
            case mod
                for m in (__glava_list modules | cut -f1)
                    echo "$name $m"
                end
            case setmonitor
                printf '%s %s\n' $name primary $name none
                for m in (__glava_list monitors | cut -f1)
                    echo "$name $m"
                end
            case setsource
                echo "$name auto"
                if command -q pactl
                    for s in (pactl list short sources 2>/dev/null | cut -f2)
                        echo "$name $s"
                    end
                end
            case '*'
                for line in (__glava_list requests)
                    set -l f (string split \t -- $line)
                    if test "$f[1]" = "$name"; and test -n "$f[3]"
                        for v in (string split ' ' -- $f[3])
                            printf '%s %s\t%s\n' $name $v $f[2]
                        end
                    end
                end
        end
    else
        for line in (__glava_list requests)
            set -l f (string split \t -- $line)
            printf '%s \t%s - %s\n' $f[1] $f[2] $f[4]
        end
    end
end

# the values of a switch (--color) or a request, with their summaries (glava --list=values)
function __glava_values
    for line in (__glava_list values)
        set -l f (string split \t -- $line)
        test "$f[1]" = "$argv[1]"; and printf '%s\t%s\n' $f[2] $f[3]
    end
end

# true when the command line holds no command yet (help, completion)
function __glava_no_command
    not __fish_seen_subcommand_from help completion
end

complete -c glava -f
complete -c glava -n __glava_no_command -a help       -d 'Show the help for a command, module, request or value'
complete -c glava -n __glava_no_command -a completion -d 'Print the zsh, bash or fish completion script'
complete -c glava -n '__fish_seen_subcommand_from help' -a '(__glava_list topics)'
complete -c glava -n '__fish_seen_subcommand_from completion' -a '(__glava_values --completion)'
complete -c glava -s h -l help        -d 'Show this help and exit'
complete -c glava -s V -l version     -d 'Show the version and build type and exit'
complete -c glava -s v -l verbose     -d 'Print backend, shader and audio details'
complete -c glava -s d -l desktop     -d 'Run as a desktop window for the detected window manager'
complete -c glava -s r -l request     -x -a '(__glava_request)' -d 'Evaluate REQUEST after rc.glsl; repeatable (glava help REQUEST)'
complete -c glava -s m -l force-mod   -x -a '(__glava_values --force-mod)' -d 'Load MODULE instead of the one rc.glsl requests'
complete -c glava -s e -l entry       -r -F -a '(__glava_list entries)' -d 'Entry file to load instead of rc.glsl'
complete -c glava -s b -l backend     -x -a '(__glava_values --backend)' -d 'Window backend'
complete -c glava -s a -l audio       -x -a '(__glava_values --audio)' -d 'Audio input backend'
complete -c glava -s s -l source      -r -F -a 'auto (command -q pactl; and pactl list short sources 2>/dev/null | cut -f2)' -d "Audio source: a PulseAudio source, or the FIFO's path with -a fifo"
complete -c glava -s D -l define      -x -a '(__glava_defines)' -d "Override the module's #define NAME; repeatable (glava help NAME)"
complete -c glava -s p -l pipe        -d 'Read @BIND from stdin as lines of BIND = value; repeatable'
# its TYPE is optional, so glava takes it attached only (--stdin=TYPE): fish would offer it as the next word
complete -c glava -s i -l stdin       -d 'Deprecated, use --pipe'
complete -c glava -s C -l copy-config -d 'Copy the installed config to the user directory to edit it'
complete -c glava -l color            -x -a '(__glava_values --color)' -d 'Color the help'
complete -c glava -l list             -x -a '(__glava_values --list)' -d 'List the names of KIND, one per line, for scripts and completion'
complete -c glava -l completion       -x -a '(__glava_values --completion)' -d 'Print the completion script for SHELL, as glava completion does'
complete -c glava -l check            -d 'Compile the shaders offscreen and exit; exit 2 on errors'
complete -c glava -l strict           -d 'With --check, fail on an unused --define or unknown word'
complete -c glava -l watch            -d 'Reload when a configuration or shader file it loaded changes'
complete -c glava -l print-window     -d 'Print the X window id once the window is mapped'
complete -c glava -l config-dir       -x -a '(__fish_complete_directories)' -d 'User configuration directory'
complete -c glava -l status-fd        -x -d 'Write events as JSON lines to descriptor FD'
complete -c glava -l monitor          -x -a '(__glava_values --monitor) (__glava_list monitors | string replace \t\t \t)' -d 'Put the window on this monitor: an output, primary or an index'
