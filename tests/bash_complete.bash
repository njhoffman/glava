#!/usr/bin/env bash
# usage: bash_complete.bash SCRIPT WORD...
# Print COMPREPLY for completing the last WORD of `WORD...` (pass '' for an
# empty last word), one match per line. Runs non-interactively, no history.
set -u
script=$1; shift
for f in /usr/share/bash-completion/bash_completion /etc/bash_completion; do
    # shellcheck source=/dev/null
    [[ -r $f ]] && { source "$f"; break; }
done
# shellcheck source=SCRIPTDIR/../completions/glava.bash
source "$script"
COMP_WORDS=("$@")
COMP_CWORD=$(( ${#COMP_WORDS[@]} - 1 ))
COMP_LINE="${COMP_WORDS[*]}"
COMP_POINT=${#COMP_LINE}
COMPREPLY=()
_glava glava "${COMP_WORDS[COMP_CWORD]}" "${COMP_WORDS[COMP_CWORD-1]:-}"
printf '%s\n' "${COMPREPLY[@]}"
