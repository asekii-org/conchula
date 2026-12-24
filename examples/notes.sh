#!/usr/bin/env bash
# Write a note in Markdown, see it rendered, and keep it if you like it.
set -euo pipefail

dir=${NOTES_DIR:-$HOME/notes}
title=$(conchula input --placeholder "Title")
text=$(conchula write --width 80 --height 12 --header "# $title" --placeholder "Markdown...")

note=$(printf '# %s\n\n%s\n' "$title" "$text")
echo "$note" | conchula format | conchula pager

if conchula confirm "Save to $dir?"; then
    mkdir -p "$dir"
    file="$dir/$(date +%F)-$(echo "$title" | tr ' A-Z' '-a-z').md"
    echo "$note" >"$file"
    conchula log --level info "saved" file "$file"
fi
