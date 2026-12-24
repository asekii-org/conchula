#!/usr/bin/env bash
# Start and stop a session from inside a script. Output meant for the screen goes to $CONCHULA_SESSION_LOG.
set -euo pipefail

eval "$(conchula session start --layout 'row(log, side:40%)')"   # also traps EXIT to stop the session

for host in alpha beta gamma; do
    CONCHULA_PANE=side conchula spin --title "checking $host" -- sleep 1
    echo "$host: up" >"$CONCHULA_SESSION_LOG"
done

pick=$(printf 'alpha\nbeta\ngamma\n' | CONCHULA_PANE=side conchula choose --header "Restart which?")
echo "restarting $pick" >"$CONCHULA_SESSION_LOG"
CONCHULA_PANE=side conchula spin --title "restarting $pick" -- sleep 2

conchula session stop
echo "restarted $pick"
