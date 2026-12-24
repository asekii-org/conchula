#!/usr/bin/env bash
# Print a CSV as a table, then pick a row and use one of its columns.
set -euo pipefail

csv='name,language,stars
fzf,Go,70000
ripgrep,Rust,52000
glow,Go,17000
bat,Rust,52000'

echo "$csv" | conchula table --print --border inner

repo=$(echo "$csv" | conchula table --return-column 1 --height 6)
echo "picked $repo"
