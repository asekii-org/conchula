#!/usr/bin/env bash
# Styled boxes side by side: `style` draws each box, `join` lays them out.
set -euo pipefail

left=$(conchula style --border rounded --border-foreground 212 --padding "1 3" --align center \
    "$(conchula style --bold --foreground 212 'conchula')" "a TUI toolkit for shell scripts")
right=$(conchula style --border double --border-foreground 57 --padding "1 3" \
    "choose  filter  input" "write   confirm spin" "table   pager   format")

conchula join --horizontal --align center "$left" "$right"
