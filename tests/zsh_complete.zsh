#!/usr/bin/env -S zsh -f
# usage: zsh_complete.zsh COMPLETION_DIR LINE
# Print the matches zsh offers for LINE (completion at its end), one per line; with ZCOMP_GROUPS=1, each as
# GROUP<TAB>MATCH, the group named for its tag (group-name '').
# Runs an interactive `zsh -f` in a zpty with history off, so nothing reaches
# the user's history file.
emulate -L zsh
zmodload zsh/zpty || exit 2
local compdir=$1 line=$2 out=${TMPDIR:-/tmp}/glava-zcomp.$$
: > $out
export HISTFILE= SHELL_HISTORY=off
zpty -b z zsh -f -i
zpty -w z "unsetopt zle_bracketed_paste 2>/dev/null; PS1=''; HISTFILE=; HISTSIZE=0; SAVEHIST=0"
zpty -w z "fpath=(${(q)compdir} \$fpath); autoload -U compinit; compinit -u -D"
if [[ ${ZCOMP_GROUPS:-} == 1 ]]; then
  # the group a match goes to: compadd's -J or -V argument (-2V options too; before the - or -- that ends compadd's options)
  zpty -w z "compadd() { local -a __m; local __g= __i; builtin compadd -O __m \"\$@\"; for (( __i = 1; __i < \$#; __i++ )); do case \${@[__i]} in (-|--) break ;; (-[[:alnum:]]#[JV]) __g=\${@[__i+1]}\$'\\t' ;; esac; done; (( \$#__m )) && print -rl -- \"\${(@)__m/#/\$__g}\" >> ${(q)out}; builtin compadd \"\$@\"; }"
  zpty -w z "zstyle ':completion:*' group-name ''"
else
  zpty -w z "compadd() { local -a __m; builtin compadd -O __m \"\$@\"; print -rl -- \$__m >> ${(q)out}; builtin compadd \"\$@\"; }"
fi
zpty -w z "zstyle ':completion:*' list-prompt ''; zstyle ':completion:*' menu no"
# the marker is the next prompt, which zle prints once the terminal is its own. A command printing it is seen before
# it has run, as zle shows the line, and the terminal itself would then take the ^U below and erase the line with it
zpty -w z "PS1='__REA''DY__'"
# each wait gives up after about 30 s (600 empty reads): a loaded CI runner can take seconds for compinit, or for
# a completion that runs glava (--list=types)
local buf waited=0
while (( waited < 600 )); do
  zpty -r -t z buf 2>/dev/null || { sleep 0.05; (( waited++ )); continue; }
  [[ $buf == *__READY__* ]] && break
done
zpty -w -n z "${line}"$'\t'
# zle reads its input in order, so the marker comes back once the completion is done. ^U clears the line as
# input; ^C would be a signal, sent at once, and would interrupt the completion
zpty -w -n z $'\C-u'
zpty -w z "print -r -- __DO''NE__"
waited=0
while (( waited < 600 )); do
  zpty -r -t z buf 2>/dev/null || { sleep 0.05; (( waited++ )); continue; }
  [[ $buf == *__DONE__* ]] && break
done
zpty -d z
sort -u $out
rm -f $out
