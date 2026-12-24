#!/usr/bin/env bash
# Spinners around slow commands; --show-output passes their output through when they finish.
set -euo pipefail

conchula spin --spinner dot --title "Counting files..." --show-output -- \
    sh -c 'sleep 1; find . -type f | wc -l'

if ! conchula spin --spinner moon --title "Trying a flaky step..." --show-error -- sh -c 'sleep 1; echo "no route" >&2; exit 3'; then
    conchula log --level error "flaky step failed"
fi
