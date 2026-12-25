#!/usr/bin/env bash
# A session with conchula's shell beside a chooser: commands typed in the shell draw in it, or in a pane they name.
# Keys: ctrl+space h moves to the shell, ctrl+space l back. Answer the chooser and leave the shell with ctrl+d to end.
set -uo pipefail

if [ -z "${CONCHULA_SESSION:-}" ]; then
    exec conchula session run --layout 'row(shell, column(menu:8, log):40%)' -- "$0"
fi

echo 'ctrl+space h: move to the shell, then try'
echo '  conchula choose a b c'
echo '  x=$(conchula choose a b c); echo "got $x"'
echo '  CONCHULA_PANE=extra conchula choose a b c'
echo '  conchula session stop'

CONCHULA_PANE=shell conchula shell &
env=$(CONCHULA_PANE=menu conchula choose --header "Environment" staging production) && echo "chose $env"
wait
