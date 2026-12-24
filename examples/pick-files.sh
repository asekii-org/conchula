#!/usr/bin/env bash
# Fuzzy-pick files below the current directory, then page through them.
set -euo pipefail

# Without input, filter lists the files below the current directory.
mapfile -t files < <(conchula filter --no-limit --header "tab marks, enter opens" --placeholder "file...")
[ "${#files[@]}" -gt 0 ] || exit 0

for f in "${files[@]}"; do
    conchula pager --show-line-numbers <"$f"
done
