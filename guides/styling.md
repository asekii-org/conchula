# Colors and defaults

## Style flags

Each part of a prompt has its own flags, named after the part:

```sh
conchula choose --cursor.foreground 208 --header.foreground "#5f87ff" one two
```

`conchula <command> --help` lists the parts.

## Variables

Every style flag has a variable, `CONCHULA_<COMMAND>_<PART>_FOREGROUND` or `_BACKGROUND`. Many other flags have one too; the
help shows it as `($CONCHULA_…)` after the flag. A flag on the command line wins over the variable.

Set your look once, in a shell profile or at the top of a script:

```bash
export CONCHULA_CHOOSE_CURSOR_FOREGROUND=208
export CONCHULA_FILTER_MATCH_FOREGROUND=208
export CONCHULA_INPUT_PROMPT="> "
export CONCHULA_FILTER_HEIGHT=15
export CONCHULA_CONFIRM_TIMEOUT=30s
```

In fish, use `set -gx CONCHULA_CHOOSE_CURSOR_FOREGROUND 208`.

Some flags have no variable, among them `--limit`, `--no-limit`, `--password` and `--default`. `conchula <command> --help` names
the variable of each flag that has one.

`conchula style` is different: its variables have no prefix (`FOREGROUND`, `BORDER`, `PADDING`, `WIDTH`, …). Set them for one
command, not with `export`:

```sh
FOREGROUND=212 BORDER=rounded conchula style "Release 1.4"
```
