# Shell and pager

## gum shell

An interactive prompt around your shell that keeps each command and its output as a block:

```sh
gum shell
gum shell --shell bash --fold none --history -
```

| Key at the prompt | Action |
| --- | --- |
| enter | run, or start a new line while the command is unfinished |
| alt+enter, ctrl+j | new line |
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

History is kept in `$XDG_STATE_HOME/gum/shell_history` (`~/.local/state` by default). `--history FILE` moves it and
`--history -` turns it off. It holds commands as typed, so avoid typing secrets in them.

`GUM_SHELL_*` variables set the defaults, for example `GUM_SHELL_FOLD=none`.

## gum pager

```sh
gum pager < README.md
git diff --color=always | gum pager
gum log --help | gum pager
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
