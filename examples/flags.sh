#!/usr/bin/env bash
# A script with flags, subcommands and a help page of its own, declared with args.
set -euo pipefail

# Without arguments, show the help page.
[ $# -gt 0 ] || set -- --help

eval "$(conchula args -- "$@" <<'EOF'
app flags.sh "Ship a build" --version 1.0.0
flag verbose "Say more" --short v

command push "Send a build"
flag env "Where to" --short e --choices staging,production --default staging
flag tag "Labels" --type strings
arg file "What to send"

command status "Show what runs where"
EOF
)"

[ "$arg_verbose" = false ] || echo "running $arg_command"

case $arg_command in
push)
    echo "sending $arg_file to $arg_env"
    for tag in ${arg_tag[@]+"${arg_tag[@]}"}; do echo "  tagged $tag"; done
    ;;
status)
    echo "staging and production are up"
    ;;
esac
