# Scripting

## Streams

- Answers go to **stdout**, the interface to **stderr**. `answer=$(conchula input)` works, `conchula input 2>/dev/null` hides
  the prompt.
- When stdin is a pipe, it carries the options or the text, and keys are read from the terminal:

```sh
git branch --format '%(refname:short)' | conchula filter --header "Branch"
```

## Exit statuses

| Status | Meaning                                                            |
|--------|--------------------------------------------------------------------|
| 0      | answered, or "yes" in `confirm`                                    |
| 1      | an error, nothing selected (esc in `choose`), or "no" in `confirm` |
| 80     | a wrong flag                                                       |
| 124    | `--timeout` ran out, except in `confirm`                           |
| 130    | aborted with ctrl+c                                                |

`conchula spin` and `conchula term` exit with the status of the command they run.

Tell "no" from "aborted" when it matters:

```bash
status=0
conchula confirm "Delete the old backups?" || status=$?
case $status in
    0) rm -r backups/old ;;
    1) echo "Kept them." ;;
    *) exit "$status" ;;
esac
```

An optional answer in a script with `set -e`:

```bash
notes=$(conchula write --header "Notes (optional)" || true)
```

## Flags and subcommands

`conchula args` reads a declaration of your script's flags, arguments and subcommands on standard input, parses the
words after `--` with it, and prints shell code that sets a variable for each:

```bash
eval "$(conchula args -- "$@" <<'EOF'
app deploy "Ship a build" --version 1.2.0
flag verbose "Say more" --short v

command push "Send a build"
flag env "Where to" --short e --choices staging,production --default staging
flag tag "Labels" --type strings
arg file "What to send"

command remote "Manage remotes"
command "remote add" "Add a remote"
arg url "Its address"
EOF
)"

case $arg_command in
push) echo "sending $arg_file to $arg_env" ;;
"remote add") echo "adding $arg_url" ;;
esac
```

The `app` line comes first. Flags and arguments before the first `command` belong to the whole script, the others to the
command above them. Lines starting with `#` are comments.

| Line                  | Options                                                               |
|-----------------------|-----------------------------------------------------------------------|
| `app NAME [HELP]`     | `--version`                                                           |
| `command PATH [HELP]` |                                                                       |
| `flag NAME [HELP]`    | `--type`, `--short`, `--default`, `--choices`, `--env`, `--negatable` |
| `arg NAME [HELP]`     | `--type`, `--default`, `--choices`, `--env`, `--optional`             |

Types are `bool`, `string`, `int`, `duration`, `strings` and `ints`. A flag is a `bool` unless it says otherwise or has a
default or choices without `--negatable`, which adds a `--no-NAME` form.

- Variables are named `arg_NAME`, with `-` turned into `_`. `--prefix` changes `arg_`.
- Every declared variable is set. One that was not given holds its default or is empty, `true` or `false` for a `bool`.
- `strings` and `ints` become arrays. A `duration` is a number of seconds.
- `arg_command` holds the chosen command, such as `remote add`, when the script declares commands.
- `--help` prints a help page and ends the script with status 0, as `--version` does when a version is declared. A wrong
  flag prints the reason and ends it with 80, a mistake in the declaration with 1.

In zsh and fish, name the shell, since the code differs. In fish, use `eval` and not `source`, which would not end the
script after `--help` or a wrong flag:

```fish
eval (printf '%s\n' 'app greet' 'arg name "Whom to greet"' | conchula args --shell fish -- $argv | string collect)
```

## Several answers

Answers are printed one per line. In bash, read them into an array:

```bash
mapfile -t files < <(conchula filter --no-limit)
[ "${#files[@]}" -gt 0 ] || exit 0
printf 'picked %s\n' "${files[@]}"
```

`mapfile` hides the status of `conchula`, so test for an empty array. `--output-delimiter` changes what separates the answers.

## Timeouts

```sh
name=$(conchula input --header "Name" --timeout 30s) || name=anonymous
conchula confirm "Restart now?" --default=false --timeout 10s && ./restart.sh
```

When time runs out, a command exits with 124. `confirm` answers with its default instead: status 0 for yes, 1 for no.
Yes is the default, so pass `--default=false` when silence must not mean yes.

## Check the version

```sh
conchula version-check '>=2.0.0' || exit 1
```

It compares with the compatibility version, 2.0.2, which stands for the set of commands and flags, not with the release
version from `conchula --version`.

## Without a terminal

Prompts need a terminal; without one and without `--timeout` they fail with exit status 1. In a script that also runs in CI, ask only when there is one:

```bash
if [ -t 2 ]; then
    env=$(conchula choose staging production)
else
    env=${DEPLOY_ENV:?set DEPLOY_ENV}
fi
```
