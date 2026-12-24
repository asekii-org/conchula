#!/usr/bin/env bash
# Run deploy.sh in a session: its output scrolls in the log pane while its conchula commands use the side panes.
# Keys: ctrl+space then h/j/k/l moves between panes, ctrl+space z zooms one.
exec conchula session run --layout 'row(log, column(menu:8, info):40%)' -- "$(dirname "$0")/deploy.sh"
