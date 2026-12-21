#!/usr/bin/env bash
# Write a Conventional Commits message step by step, then commit the staged changes.
set -euo pipefail

git diff --cached --quiet && { gum log --level warn "nothing staged"; exit 1; }

type=$(gum choose --header "Type" feat fix docs refactor perf test build ci chore)
scope=$(gum input --placeholder "scope (optional)")
[ -n "$scope" ] && scope="($scope)"
summary=$(gum input --value "$type$scope: " --placeholder "summary" --char-limit 72)
body=$(gum write --placeholder "Details (enter to finish, ctrl+j for a new line, esc to skip)" || true)

printf '%s\n\n%s\n' "$summary" "$body" | gum format -t code
gum confirm "Commit this?" && git commit -m "$summary" ${body:+-m "$body"}
