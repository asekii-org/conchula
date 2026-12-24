#!/usr/bin/env bash
# Run deploy.sh in a session whose side panes are titled boxes, with a gap beside the log and limits on their width.
# Keys: ctrl+space then h/j/k/l moves between panes, ctrl+space z zooms one.
exec conchula session run --border.foreground 99 \
    --layout 'row(log, column(box(menu, title="Deploy", padding="0 1"):8, box(info, title="Progress", padding="0 1"), gap=0):40%:24..60, gap=1)' \
    -- "$(dirname "$0")/deploy.sh"
