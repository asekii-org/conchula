#!/usr/bin/env bash
# A deploy script for session-run.sh: plain output lands in the log pane, conchula commands in the named panes.
set -euo pipefail

env=$(CONCHULA_PANE=menu conchula choose --header "Environment" staging production)
CONCHULA_PANE=info conchula spin --title "building for $env" -- sleep 2
echo "built release for $env"
for step in migrate upload restart; do
    CONCHULA_PANE=info conchula spin --title "$step" -- sleep 1
    echo "$step: ok"
done
CONCHULA_PANE=info conchula confirm "Announce on $env?" && echo "announced"
