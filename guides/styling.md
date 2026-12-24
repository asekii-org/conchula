# Colors and defaults

## Style flags

Each part of a prompt has its own flags, named after the part:

```sh
gum choose --cursor.foreground 208 --header.foreground "#5f87ff" one two
```

`gum <command> --help` lists the parts.

## Variables

Every style flag has a variable, `GUM_<COMMAND>_<PART>_FOREGROUND` or `_BACKGROUND`. Many other flags have one too; the
help shows it as `($GUM_…)` after the flag. A flag on the command line wins over the variable.

Set your look once, in a shell profile or at the top of a script:

```bash
export GUM_CHOOSE_CURSOR_FOREGROUND=208
export GUM_FILTER_MATCH_FOREGROUND=208
export GUM_INPUT_PROMPT="> "
export GUM_FILTER_HEIGHT=15
export GUM_CONFIRM_TIMEOUT=30s
```

In fish, use `set -gx GUM_CHOOSE_CURSOR_FOREGROUND 208`.

Some flags have no variable, among them `--limit`, `--no-limit`, `--password` and `--default`. `gum <command> --help` names
the variable of each flag that has one.

`gum style` is different: its variables have no prefix (`FOREGROUND`, `BORDER`, `PADDING`, `WIDTH`, …). Set them for one
command, not with `export`:

```sh
FOREGROUND=212 BORDER=rounded gum style "Release 1.4"
```
