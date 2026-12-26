# Shell, pager and editor

## conchula shell

An interactive prompt around your shell that keeps each command and its output as a block. The next prompt follows the latest output in the scrollback, as in a regular terminal:

```sh
conchula shell
conchula shell --shell bash --fold none --history -
```

| Key at the prompt              | Action                                                   |
|--------------------------------|----------------------------------------------------------|
| enter                          | run, or start a new line while the command is unfinished |
| shift+enter, alt+enter, ctrl+j | new line                                                 |
| alt+shift+w                    | wrap lines                                               |
| tab                            | complete commands, files and variables                   |
| up, down                       | history                                                  |
| ctrl+r                         | search history                                           |
| ctrl+z, ctrl+y                 | undo, redo                                               |
| ctrl+o                         | fold or unfold the last block                            |
| esc                            | go to the output                                         |
| ctrl+c, ctrl+d                 | interrupt, quit                                          |

| Key in the output | Action                            |
|-------------------|-----------------------------------|
| ctrl+n, ctrl+p    | next, previous command            |
| `o`, `O`          | fold one, fold all                |
| `r`, `R`          | run again, put back in the prompt |
| `d`               | drop the block                    |
| `i`, `a`, esc     | back to the prompt                |

sh, bash, zsh and fish read their startup files once, when the prompt opens, so your aliases and functions work. The
directory, variables, aliases and functions a line sets are there for the next one:

```
cd src && ls
export EDITOR=vim
```

Other shells keep only what `cd`, `export` and `unset` change on a line of their own.

Programs that need the whole terminal, such as `vim`, `top` or the pager of `git log`, open full screen by themselves and
return to the prompt when they end. Press `!` on an empty prompt to open the next command full screen from the start, such
as `ssh host`. The prompt shows `!` until you run it; esc, ctrl+c or backspace on the empty line goes back.

Lines starting with `/` are commands of the prompt: `/fold`, `/clear`, `/drop`, `/rerun`, `/recall`, `/history`, `/wrap`,
`/split`, `/help`, `/quit`. The path of a program, such as `/usr/bin/env`, runs as typed; type `//` for any other line that starts
with a slash. `clear` empties the output, and `exit` on its own leaves.

History is kept in `$XDG_STATE_HOME/conchula/shell_history` (`~/.local/state` by default). `--history FILE` moves it and
`--history -` turns it off. It holds commands as typed, so avoid typing secrets in them.

`CONCHULA_SHELL_*` variables set the defaults, for example `CONCHULA_SHELL_FOLD=none`.

The top edge of the box shows the directory and the git branch on the left, and on the right the exit code of the last
command unless it was 0 and its duration from one second on. With `--border none` they are at the end of the line of keys.
The round ends of the directory and the branch are powerline symbols, so the terminal needs a font that has them, such as a
Nerd Font.

### Several shells at once

Press `ctrl+space` then `v` to open another shell to the right, or `s` for one below; `/split right` and `/split down` do
the same. The new shell starts with the directory, variables, aliases and functions of the one you split. After that each
has its own, along with its output and its running command.

| Key after `ctrl+space` | Does                                    |
|------------------------|-----------------------------------------|
| `h` `j` `k` `l`        | goes to the shell that way              |
| `o`                    | goes to the next shell                  |
| `H` `J` `K` `L`        | moves the edge between two shells       |
| `z`                    | zooms the shell, or shows all again     |
| `x`                    | closes the shell, unless a command runs |

After `ctrl+space` the bottom line lists the keys that apply and the frame of the shell they act on lights up, until you
press one. esc or a click cancels.

Dragging the edge where two shells meet resizes them too; the pointer shows a resize arrow over it.

While a full-screen program runs, `j` and `k` switch between its terminal and the inline prompt before moving to another
shell. `exit`, ctrl+d and `/quit` close one shell; the last one ends the program.

## conchula status

Prints the same line for the prompt of your own shell:

```sh
conchula status
conchula status --width 80 --exit-code 1 --duration 2s
```

`--width` puts the exit code and the duration at the right edge. When the line is too narrow, a long directory is
shortened first, then the duration is dropped, then the branch.
`--min-duration` sets how long a command takes before its duration is shown. `--shell` marks the colors the way the shell
needs to measure its prompt, so always give it inside a prompt. The `--directory.*`, `--branch.*`, `--exit-code.*` and
`--duration.*` flags set the styles.

In `~/.zshrc`:

```zsh
zmodload zsh/datetime
setopt prompt_subst
_status_begin() { _status_start=$EPOCHREALTIME }
_status_show() {
  local code=$? ms=0
  [[ -n $_status_start ]] && (( ms = (EPOCHREALTIME - _status_start) * 1000 ))
  _status_start=
  _status=$(conchula status --shell zsh --width $COLUMNS --exit-code $code --duration ${ms%.*}ms)
}
preexec_functions+=(_status_begin)
precmd_functions+=(_status_show)
PROMPT='${_status}'$'\n''%# '
```

In `~/.bashrc` (bash 5 or later):

```bash
_status_show() {
  local code=$? ms=0
  [[ $_status_start ]] && ms=$(( (${EPOCHREALTIME/[.,]/} - _status_start) / 1000 ))
  _status_start=
  _status=$(conchula status --shell bash --width "${COLUMNS:-0}" --exit-code "$code" --duration "${ms}ms")
}
PS0='${_status_none[_status_start=${EPOCHREALTIME/[.,]/}]}'
PROMPT_COMMAND="_status_show${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
PS1='${_status}\n\$ '
```

In `~/.config/fish/config.fish`:

```fish
function fish_prompt
    set -l code $status
    conchula status --shell fish --width $COLUMNS --exit-code $code --duration "$CMD_DURATION"ms
    echo
    echo -n '> '
end
```

Keep the single quotes around `${_status}`: a branch name is then only shown, never run.

## conchula pager

```sh
conchula pager < README.md
git diff --color=always | conchula pager
conchula log --help | conchula pager
```

Documents (Markdown, reStructuredText, man pages, AsciiDoc) are rendered; code, logs and colored text are shown as they
are.

| Key             | Action                               |
|-----------------|--------------------------------------|
| `h` `j` `k` `l` | move, as in Kakoune                  |
| `/`, `?`, `n`   | search forward, backward, next match |
| `y`             | copy                                 |
| ctrl+w          | wrap lines                           |
| alt+c           | change how code blocks are shown     |
| alt+r           | show the source                      |
| `:42`           | go to line 42                        |
| f1, `q`         | help, quit                           |

A drag selects in the pager; hold shift to select with the terminal instead. `--show-line-numbers` numbers the lines
and `--code-blocks wrap|cut|scroll|box` sets how long code lines are shown.

## conchula edit

```sh
conchula edit notes.md
conchula edit --no-soft-wrap src/main.cr
```

A file that does not exist is created by the first save. The editor starts in normal mode, where keys move, select and
change text as in Kakoune; `i` starts typing and esc stops it.

| Key                       | Action                                  |
|---------------------------|-----------------------------------------|
| `h` `j` `k` `l`, `w`, `x` | move, select a word, select a line      |
| `i`, `a`, `o`             | type before, after, on a new line below |
| `d`, `c`                  | delete, change                          |
| `y`, `p`                  | copy, paste                             |
| `u`, `U`                  | undo, redo                              |
| `/`, `n`                  | search, next match                      |
| ctrl+s                    | save                                    |
| ctrl+q, ctrl+c            | quit, abort                             |
| f1                        | list every key                          |

Leaving with unsaved changes asks first: `s` saves, `d` discards and esc goes back. When another program changed the
file, saving asks too: `o` overwrites it and `r` takes the text on disk.
A second ctrl+c leaves without saving.

`--no-show-line-numbers`, `--no-soft-wrap` and `--no-show-help` turn those parts off, and `CONCHULA_EDIT_*` variables
set the defaults.
