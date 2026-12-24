#!/usr/bin/env bash
# Pick examples from a list and run them one after another; `make examples` runs this with the built conchula.
set -uo pipefail

dir=$(cd "$(dirname "$0")" && pwd)
# Scripts that other examples call, not meant to run on their own.
helpers=(deploy.sh run.sh)

# One option per example: "name  description" shown, the file name returned.
options=()
for file in "$dir"/*.sh "$dir"/*.fish; do
    name=$(basename "$file")
    [[ " ${helpers[*]} " == *" $name "* ]] && continue
    about=$(sed -n '2s/^# *//p' "$file")
    options+=("$(printf '%-18s %s' "$name" "$about")	$name")
done

while true; do
    mapfile -t picked < <(conchula choose --no-limit --ordered --label-delimiter $'\t' \
        --header "Examples: x marks, enter runs, esc quits" "${options[@]}"; echo "status $?")
    # The last line carries choose's status: esc or ctrl+c ends the loop.
    [ "${picked[-1]}" = "status 0" ] || exit 0
    unset 'picked[-1]'
    mapfile -t picked < <(printf '%s\n' "${picked[@]}" | grep -v '^$')
    if [ "${#picked[@]}" -eq 0 ]; then
        conchula log --level info "mark examples with x first"
        continue
    fi

    for name in "${picked[@]}"; do
        conchula style --bold --foreground 212 --margin "1 0 0 0" "▶ $name"
        case $name in
            *.fish) fish "$dir/$name" ;;
            *) bash "$dir/$name" ;;
        esac
        status=$?
        [ "$status" -eq 0 ] || conchula log --level warn "$name ended" status "$status"
    done

    conchula confirm "Run more examples?" || exit 0
done
