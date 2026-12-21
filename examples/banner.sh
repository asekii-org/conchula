#!/usr/bin/env bash
# Styled boxes side by side: `style` draws each box, `join` lays them out.
set -euo pipefail

left=$(gum style --border rounded --border-foreground 212 --padding "1 3" --align center \
    "$(gum style --bold --foreground 212 'gum')" "glamorous shell scripts")
right=$(gum style --border double --border-foreground 57 --padding "1 3" \
    "choose  filter  input" "write   confirm spin" "table   pager   format")

gum join --horizontal --align center "$left" "$right"
