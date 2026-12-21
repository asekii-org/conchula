#!/usr/bin/env bash
# A session with a shell in a terminal pane beside the log, and less opened on a terminal by the script.
# Keys: ctrl+space l moves to the shell, ctrl+space h back to the log; q leaves less.
set -uo pipefail

if [ -z "${GUM_SESSION:-}" ]; then
    exec gum session run --layout 'row(log, term:50%)' -- "$0"
fi

echo "less opens here on a terminal; q closes it"
gum term -- less "$(dirname "$0")/README.md"
echo "less exited with $?"
echo "the right pane is a shell: try gum choose a b c there"
until gum confirm "End the session?"; do :; done
