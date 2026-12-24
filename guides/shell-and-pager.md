# Shell, pager and editor

## conchula shell

An interactive prompt around your shell that keeps each command and its output as a block:

```sh
conchula shell
conchula shell --shell bash --fold none --history -
```

| Key at the prompt | Action |
| --- | --- |
| enter | run, or start a new line while the command is unfinished |
| shift+enter, alt+enter, ctrl+j | new line |
| alt+shift+w | wrap lines |
| tab | complete |
| up, down | history |
| ctrl+r | search history |
| ctrl+z, ctrl+y | undo, redo |
| ctrl+o | fold or unfold the last block |
| esc | go to the output |
| ctrl+c, ctrl+d | interrupt, quit |

| Key in the output | Action |
| --- | --- |
| ctrl+n, ctrl+p | next, previous command |
| `o`, `O` | fold one, fold all |
| `r`, `R` | run again, put back in the prompt |
| `d` | drop the block |
| `i`, `a`, esc | back to the prompt |

Start a line with `!` to run a program that needs the whole terminal, such as an editor or `top`:

```
!vim notes.md
```

Lines starting with `/` are commands of the prompt: `/fold`, `/clear`, `/drop`, `/rerun`, `/recall`, `/history`, `/wrap`,
`/help`, `/quit`. Type `//` for a line that starts with a slash.

History is kept in `$XDG_STATE_HOME/conchula/shell_history` (`~/.local/state` by default). `--history FILE` moves it and
`--history -` turns it off. It holds commands as typed, so avoid typing secrets in them.

`CONCHULA_SHELL_*` variables set the defaults, for example `CONCHULA_SHELL_FOLD=none`.

## conchula pager

```sh
conchula pager < README.md
git diff --color=always | conchula pager
conchula log --help | conchula pager
```

Documents (Markdown, reStructuredText, man pages, AsciiDoc) are rendered; code, logs and colored text are shown as they
are.

| Key | Action |
| --- | --- |
| `h` `j` `k` `l` | move, as in Kakoune |
| `/`, `?`, `n` | search forward, backward, next match |
| `y` | copy |
| ctrl+w | wrap lines |
| alt+c | change how code blocks are shown |
| alt+r | show the source |
| `:42` | go to line 42 |
| f1, `q` | help, quit |

A drag selects in the pager; hold shift to select with the terminal instead. `--show-line-numbers` numbers the lines
and `--code-blocks wrap|cut|scroll|box` sets how long code lines are shown.

## conchula edit

```sh
conchula edit notes.md
conchula edit --no-soft-wrap src/main.cr
```

A file that does not exist is created by the first save. The editor starts in normal mode, where keys move, select and
change text as in Kakoune; `i` starts typing and esc stops it.

| Key | Action |
| --- | --- |
| `h` `j` `k` `l`, `w`, `x` | move, select a word, select a line |
| `i`, `a`, `o` | type before, after, on a new line below |
| `d`, `c` | delete, change |
| `y`, `p` | copy, paste |
| `u`, `U` | undo, redo |
| `/`, `n` | search, next match |
| ctrl+s | save |
| ctrl+q, ctrl+c | quit, abort |
| f1 | list every key |

Leaving with unsaved changes asks first: `s` saves, `d` discards and esc goes back. When another program changed the
file, saving asks too: `o` overwrites it and `r` takes the text on disk.
A second ctrl+c leaves without saving.

`--no-show-line-numbers`, `--no-soft-wrap` and `--no-show-help` turn those parts off, and `CONCHULA_EDIT_*` variables
set the defaults.
