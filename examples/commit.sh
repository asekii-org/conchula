#!/usr/bin/env bash
# Write a Conventional Commits message step by step, then commit the staged changes.
set -euo pipefail

git diff --cached --quiet && { conchula log --level warn "nothing staged"; exit 1; }

type=$(conchula choose --header "Type" feat fix docs refactor perf test build ci chore)
scope=$(conchula input --placeholder "scope (optional)")
[ -n "$scope" ] && scope="($scope)"
summary=$(conchula input --value "$type$scope: " --placeholder "summary" --char-limit 72)
body=$(conchula write --placeholder "Details (enter to finish, ctrl+j for a new line, esc to skip)" || true)

printf '%s\n\n%s\n' "$summary" "$body" | conchula format -t code
conchula confirm "Commit this?" && git commit -m "$summary" ${body:+-m "$body"}
