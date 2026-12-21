#!/usr/bin/env bash
# Print a CSV as a table, then pick a row and use one of its columns.
set -euo pipefail

csv='name,language,stars
gum,Go,22000
gum-cr,Crystal,1
glow,Go,17000
bat,Rust,52000'

echo "$csv" | gum table --print --border rounded

repo=$(echo "$csv" | gum table --return-column 1 --height 6)
echo "picked $repo"
