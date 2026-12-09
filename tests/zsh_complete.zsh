#!/usr/bin/env -S zsh -f
# usage: zsh_complete.zsh COMPLETION_DIR LINE
# Print the matches zsh offers for LINE (completion at its end), one per line.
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
zpty -w z "compadd() { local -a __m; builtin compadd -O __m \"\$@\"; print -rl -- \$__m >> ${(q)out}; builtin compadd \"\$@\"; }"
zpty -w z "zstyle ':completion:*' list-prompt ''; zstyle ':completion:*' menu no; print -r -- __READY__"
local buf
while zpty -r -t z buf 2>/dev/null || sleep 0.05; do
  [[ $buf == *__READY__* ]] && break
done
zpty -w -n z "${line}"$'\t'
# zle reads its input in order, so the marker comes back once the completion is done. ^U clears the line as
# input; ^C would be a signal, sent at once, and would interrupt the completion
zpty -w -n z $'\C-u'
zpty -w z "print -r -- __DO''NE__"
local waited=0
while (( waited++ < 200 )); do
  zpty -r -t z buf 2>/dev/null || { sleep 0.05; continue; }
  [[ $buf == *__DONE__* ]] && break
done
zpty -d z
sort -u $out
rm -f $out
