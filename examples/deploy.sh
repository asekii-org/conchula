#!/usr/bin/env bash
# A deploy script for session-run.sh: plain output lands in the log pane, gum commands in the named panes.
set -euo pipefail

env=$(GUM_PANE=menu gum choose --header "Environment" staging production)
GUM_PANE=info gum spin --title "building for $env" -- sleep 2
echo "built release for $env"
for step in migrate upload restart; do
    GUM_PANE=info gum spin --title "$step" -- sleep 1
    echo "$step: ok"
done
GUM_PANE=info gum confirm "Announce on $env?" && echo "announced"
