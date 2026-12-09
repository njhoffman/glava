# fish completion for glava (printed by `glava --completion=fish`)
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

complete -c glava -f
complete -c glava -s h -l help        -d 'show help and exit'
complete -c glava -s V -l version     -d 'show the version and exit'
complete -c glava -s v -l verbose     -d 'print details while running'
complete -c glava -s d -l desktop     -d 'run as a desktop window'
complete -c glava -s r -l request     -x -a '(__glava_request)' -d 'evaluate a request after rc.glsl'
complete -c glava -s m -l force-mod   -x -a '(__glava_list modules)' -d 'load this module'
complete -c glava -s e -l entry       -r -F -a '(__glava_list entries)' -d 'entry file instead of rc.glsl'
complete -c glava -s b -l backend     -x -a '(__glava_list backends)' -d 'window backend'
complete -c glava -s a -l audio       -x -a '(__glava_list audio)' -d 'audio input backend'
complete -c glava -s s -l source      -r -F -a 'auto (command -q pactl; and pactl list short sources 2>/dev/null | cut -f2)' -d 'audio source: PulseAudio source or FIFO path'
complete -c glava -s D -l define      -x -a '(__glava_defines)' -d "override the module's #define NAME (NAME=VALUE)"
complete -c glava -s p -l pipe        -d 'read @BIND values from stdin (--pipe=BIND[:TYPE])'
# its TYPE is optional, so glava takes it attached only (--stdin=TYPE): fish would offer it as the next word
complete -c glava -s i -l stdin       -d 'read one value from stdin (deprecated, --stdin=TYPE)'
complete -c glava -s C -l copy-config -d 'copy the installed config to the user directory'
complete -c glava -l color            -x -a 'auto always never' -d 'color help output'
complete -c glava -l list             -x -a 'modules requests backends audio types entries options defines monitors' -d 'list names for completion'
complete -c glava -l completion       -x -a 'zsh bash fish' -d 'print a completion script'
complete -c glava -l check            -d 'compile the shaders offscreen; exit 2 on errors'
complete -c glava -l strict           -d 'with --check, fail on an unused --define'
complete -c glava -l print-window     -d 'print the X window id once it is mapped'
complete -c glava -l config-dir       -x -a '(__fish_complete_directories)' -d 'user configuration directory'
complete -c glava -l status-fd        -x -d 'events as JSON lines on descriptor FD'
complete -c glava -l monitor          -x -a 'primary none (__glava_list monitors | string replace \t\t \t)' -d 'put the window on this monitor'
