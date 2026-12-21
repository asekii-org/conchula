#!/usr/bin/env bash
# Start and stop a session from inside a script. Output meant for the screen goes to $GUM_SESSION_LOG.
set -euo pipefail

eval "$(gum session start --layout 'row(log, side:40%)')"   # also traps EXIT to stop the session

for host in alpha beta gamma; do
    GUM_PANE=side gum spin --title "checking $host" -- sleep 1
    echo "$host: up" >"$GUM_SESSION_LOG"
done

pick=$(printf 'alpha\nbeta\ngamma\n' | GUM_PANE=side gum choose --header "Restart which?")
echo "restarting $pick" >"$GUM_SESSION_LOG"
GUM_PANE=side gum spin --title "restarting $pick" -- sleep 2

gum session stop
echo "restarted $pick"
