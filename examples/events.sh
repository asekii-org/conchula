#!/usr/bin/env bash
# Two choosers side by side in a session; the script reacts to each answer as an event, in any order.
set -uo pipefail

if [ -z "${CONCHULA_SESSION:-}" ]; then
    exec conchula session run --layout 'column(row(size, color):8, log)' -- "$0"
fi

ask() {
    local answer
    answer=$(CONCHULA_PANE=$1 conchula choose --header "$1" "${@:2}") || answer=none
    conchula session emit "$1" "$answer"
}

ask size small medium large &
ask color red green blue &

conchula session events size color --count 2 | while read -r name answer; do
    echo "$name: $answer"
done
wait
