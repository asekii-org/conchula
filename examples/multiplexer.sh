#!/usr/bin/env bash
# A terminal multiplexer: shells side by side, a second tab, and new splits opened from any shell.
# Keys: ctrl+space starts a pane key: h/j/k/l move, n/p switch tabs, z zooms, f folds, F unfolds.
# In a shell: `$MUX` splits off another shell, `$MUX top` a program, and `conchula session stop` ends it all.
set -uo pipefail

# Outside a session: start one that runs this script. The shells in the `term` panes inherit MUX.
if [ -z "${CONCHULA_SESSION:-}" ]; then
    MUX="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
    export MUX
    exec conchula session run --layout 'column(stack(row(term-left, term-right), term-tab), log:5)' -- "$MUX" --main
fi

# The session's own script: the session lives until this ends.
if [ "${1:-}" = "--main" ]; then
    echo 'ctrl+space, then h/j/k/l: move   n/p: tabs   z: zoom   f/F: fold, unfold'
    echo '$MUX: split off a shell   $MUX top: split off a program'
    echo 'conchula session stop: end the session'
    exec tail -f /dev/null
fi

# From a shell in the session: a pane name the layout does not have opens beside the focused pane and closes with
# its command. In the background, so the shell that asked stays free.
[ $# -gt 0 ] || set -- "${SHELL:-/bin/sh}"
CONCHULA_PANE="split-$$" nohup conchula term -- "$@" >/dev/null 2>&1 &
