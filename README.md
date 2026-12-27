# conchula (Crystal)

A TUI toolkit for shell scripts, in Crystal: prompts, styling and pane sessions as commands. It prompts, picks, styles and formats from the command line, shows scripts in sessions of panes, and has a shell and a pager of its own. The name is Latin for "little shell".

The binary is `conchula`. Most flags can also be set with a `CONCHULA_*` environment variable, which `--help` names.

## Build

```sh
shards install
make install        # bin/conchula and bin/conchula-service into ~/.local/bin, with bash, zsh and fish completions and the man page
```

`conchula` is a small C program (`client/conchula.c`, built with `cc`) that runs `conchula-service`, the Crystal program, from its own directory or `PATH`; install both side by side. In a session it hands the command to the session server instead, so a script's conchula commands start in about a millisecond and draw in the server's panes.

`make install PREFIX=/usr/local` installs elsewhere; `make uninstall` takes the same `PREFIX`. `make spec` builds the client and runs the specs.

`make package` builds `dist/conchula-VERSION.tar.gz` and a self-installing `dist/conchula-VERSION.run` with
[Packager](https://github.com/shpeckman/Packager) from `packager.json`: both binaries, completions, the man page and
the docs under `share/doc/conchula`. `./conchula-VERSION.run --prefix ~/.local` installs it; `--verify` and `--list` check it
first. `conchula-service` links `libcrypto`, `libgc`, `libpcre2-8` and `libz` dynamically, so the target needs those.

Needs Crystal 1.23 or later. `format`, `edit` and `pager` are built on the [calamus](https://github.com/asekii-org/calamus) editor and pager, which parses documents with the `docutil` shard, edits text with `texteditutil` and highlights code with tree-sitter grammars through `treesitter`.

## Commands

| Command                      | Does                                                                                                   |
|------------------------------|--------------------------------------------------------------------------------------------------------|
| `choose`                     | Choose an option from a list of choices                                                                |
| `confirm`                    | Ask a user to confirm an action                                                                        |
| `edit`                       | Edit a file (`conchula edit notes.md`)                                                                 |
| `file`                       | Pick a file from a folder                                                                              |
| `filter`                     | Filter items from a list                                                                               |
| `format`                     | Format markdown (or reStructuredText, man pages, AsciiDoc), code, emoji shortcodes or a style template |
| `input`                      | Prompt for some input                                                                                  |
| `join`                       | Join text vertically or horizontally                                                                   |
| `pager`                      | Scroll through a file (`conchula pager README.md`, `.gz` too); documents are rendered                  |
| `args`                       | Give a script flags, subcommands and a help page                                                       |
| `session run\|start\|stop`   | Show the conchula commands of a script in panes, beside its output                                     |
| `session emit\|events`       | Send events between the commands of a session, and wait for them                                       |
| `shell`                      | Run commands from a prompt line with their output in a pager                                           |
| `spin`                       | Display spinner while running a command                                                                |
| `status`                     | Print the directory, branch, exit code and duration for a prompt                                       |
| `term`                       | Run a program on a terminal in conchula's screen or a session pane (`conchula term -- htop`)           |
| `style`                      | Apply coloring, borders, spacing to text                                                               |
| `table`                      | Render a table of data                                                                                 |
| `write`                      | Prompt for long-form text                                                                              |
| `log`                        | Log messages to output                                                                                 |
| `version-check`              | Semver check the compatibility version                                                                 |
| `completion bash\|zsh\|fish` | Print a shell completion script (hidden)                                                               |
| `man`                        | Print the roff man page (hidden)                                                                       |

Results go to stdout, the interface to stderr, and keys are read from `/dev/tty` when stdin is piped. Ctrl+C exits with status 130, `--timeout` with 124, errors with 1, flag errors with 80.

```sh
TYPE=$(conchula choose fix feat docs)
SCOPE=$(conchula input --placeholder scope)
conchula confirm "Commit?" && git commit -m "$TYPE($SCOPE): $(conchula write)"
conchula format -t template "{--bold done} in $(printf %.1fs 1.25)"
```

### Sessions

`conchula session run` runs a script on a screen of panes. Its output goes to the `log` pane, and each conchula command it runs draws in the pane `CONCHULA_PANE` names (the focused one by default) instead of taking the whole terminal; results still go to the script's stdout. When the script ends, the log is printed and conchula exits with the script's status.

```sh
conchula session run --layout 'row(log, column(menu, preview):40%)' -- ./deploy.sh
# in deploy.sh:
ENV=$(CONCHULA_PANE=menu conchula choose staging production)
```

A script can also start and stop a session itself. `start` prints the variables to export and an `EXIT` trap that stops the session should the script end first (it replaces an `EXIT` trap set before); send output to `$CONCHULA_SESSION_LOG` to show it in the log pane, since the session draws over the terminal and reads the keyboard:

```sh
eval "$(conchula session start --layout 'row(log, side:30)')"
make >"$CONCHULA_SESSION_LOG" 2>&1
NAME=$(CONCHULA_PANE=side conchula input --placeholder name)
conchula session stop
```

- A layout nests `row(…)`, `column(…)`, `stack(…)` (tabs, or title rows with `titles=rows`) and `box(…)` (a border) around pane names, with options such as `gap=1`, `padding=1` and `title="Deploy"` after them. A size after `:` is a cell count, a percentage, or `Nfr` for a weighted share of the rest; `:20..60` after it limits the size in cells. A pane named by `CONCHULA_PANE` but missing from the layout opens beside the focused pane and closes when its command ends; two commands for one pane take turns.
- `ctrl+space` starts a pane key: `h`/`j`/`k`/`l` or arrows move focus, `o` cycles, `z` zooms, `f` folds a pane of a column to its title and `F` unfolds all, `x` closes, `n`/`p` switch tabs, `H`/`J`/`K`/`L` move the divider beside the pane. The bottom line lists the keys that apply until you press one; esc cancels. A drag moves a divider too. A click on a title opens its pane; a click focuses a pane and reaches the prompt in it, which needs no `--mouse` there.
- ctrl+c aborts the conchula command of the focused pane (status 130), or interrupts the script when the pane runs none. A session started with `start` ends with `stop` or with the shell that started it.
- `conchula session emit NAME [DATA]` sends an event to the other commands of the session, and `conchula session events [NAME…]` prints them as they come, so a script can react to several panes in any order. `--count` and `--timeout` end the wait.
- A command that only draws, such as `spin`, leaves the focus where it is. The log terminal takes the log pane's size.
- Inside a session, `conchula` sends its arguments, pane, working directory, environment and its stdin, stdout and stderr over the session socket, and the server runs the command in a pane; `conchula` exits with its status. Calling `conchula-service` directly skips the session.
- A pane whose name starts with `term` runs `$SHELL` on a terminal while no conchula command uses it, so `row(log, term:50%)` puts a shell beside the log; the conchula commands run there draw in the session's panes. ctrl+c goes to the shell.
- `conchula term -- htop` runs a program on a terminal in its pane, as `conchula term` without a session does on the whole screen, and exits with its status. A command that hands over the terminal, such as `write` opening `$EDITOR`, runs that program on a terminal in its pane too.
- In a terminal, wherever it runs, a drag selects text, a double click a word and a triple click a line; letting go copies the selection to the clipboard (`wl-copy`, `xclip`, `xsel` or `pbcopy`, else OSC 52). A program that reads the mouse gets it instead, unless alt is held. The wheel scrolls the history, a key goes back to the bottom.

### Shell

`conchula shell` runs each command line from a prompt in `$SHELL` on a pseudo-terminal and shows it as a block in a pager, with the next prompt directly after the output as in a regular terminal. One box (`--border`, `rounded` by default; `none` drops it) shows the working directory, the git branch and how the last command went on its top edge, and the keys on its bottom edge.

- **Blocks.** A header shows ✓, ✗ or ⋯ (running), `#n`, the exit code or signal, how long it took and the command; the output follows, colours kept. Output longer than `--block-height` lines (15, `0` for no box) sits in a box that shows its end and scrolls. `--fold auto` (the default) boxes output but shows a failed command's whole, `all` boxes every block and `none` none.
- **Prompt.** It follows the latest output in the scrollback and grows to `--max-lines` lines (10). Enter runs the text, or goes on to a new line while it reads as unfinished (a trailing `\`, `|` or `&&`, an open quote, bracket, `if`, loop, `case`, `{` or heredoc); enter on an empty last line runs it as it is. shift+enter, alt+enter or ctrl+j adds a line, alt+shift+w toggles wrapping, shift with the arrows, home or end (and alt+shift for words) selects, as do a drag, a double click and a triple click, `up`/`down` on the first or last line walk the history in `$XDG_STATE_HOME/conchula/shell_history`, and ctrl+r brings back the latest entry holding the text typed so far (again for older ones, esc for the text). alt+up/alt+down and shift+pgup/shift+pgdown move through the output, ctrl+o folds the last block, ctrl+c interrupts the running command, and ctrl+d on an empty prompt quits.
- **Output.** esc moves there; the pager's keys work, and `ctrl+n`/`ctrl+p` move between commands, `o` folds one (box, whole, header only), `O` folds all, `r` runs it again, `R` puts it in the prompt, `d` drops it, and `alt+i o`/`alt+a o` select a command's output or all of it. `i`, `a` or esc go back to the prompt and `q` quits. A click on a header folds the block, a double click puts its command in the prompt.
- **Commands.** `/` on an empty prompt takes a command instead (`//` types a `/`, and the path of a program runs as typed): `fold [box|full|header] [n|all]`, `clear`, `drop [n]`, `rerun [n]`, `recall [n]`, `history [text]`, `help`, `quit` and the pager's `wrap`. `n` is the `#n` a header shows; without one a command acts on the block at the output's cursor, or the last block from the prompt. `tab` completes, the hint line lists what fits, `up`/`down` walk the commands taken, and backspace on an empty line or esc go back. While a command runs, `/` goes to it as input. The output's `:` prompt takes the same commands.
- **State.** sh, bash, zsh and fish read their startup files once, when the prompt opens, and the directory, variables, aliases and functions a line sets are there for the next. Other shells keep only what `cd`, `export` and `unset` change on a line of their own. `clear` empties the output, and `exit` on its own leaves.
- **Completion.** `tab` completes commands, files and variables as the shell would write them, and the hint line lists the candidates when there are several.
- **Full screen.** A program that takes over the terminal, such as an editor, `top` or the pager of `git log`, moves to a terminal in place of the output by itself and comes back when it ends. `!` on an empty prompt starts the next command there (esc, ctrl+c or backspace goes back); its block keeps the text the terminal showed last. `ctrl+space j` moves to the prompt while it runs and `ctrl+space k` back.
- **Splits.** `ctrl+space` then `v` or `s`, or `/split right` and `/split down`, opens another shell beside or below this
  one. It starts with the directory, variables and aliases of the first, and runs its own commands. `ctrl+space` then `h`
  `j` `k` `l` moves between them, `x` closes one, `z` zooms it.
- **Limits.** A block keeps colours, `\r` progress lines and backspaces; output that moves the cursor needs `!`.

### Examples

[`examples/`](examples/) holds small scripts for each command and for sessions, in bash and fish. `make examples` lets you pick
some from a list and runs them with the conchula you just built.

### Guides

[`guides/`](guides/README.md) explains conchula by topic: first steps, scripting, prompts, output, styling, sessions, the
shell, pager and editor, and [calling conchula from Crystal](guides/crystal.md).

## Behavior notes

- `conchula --version` prints the release version; `version-check` compares against the compatibility version, 2.0.2, which stands for the set of commands and flags.
- `format -t template` replaces each `{…}` segment with its words in the style its `conchula style` flags give, quoted as in a shell: `{--foreground 212 --bold "all good"}`. `\{` and `\}` are literal braces; an unclosed or nested brace is an error. Variables, loops and `printf` stay with the shell.
- `table` lets you pick a row; `--print` prints the table instead.
- Interactive commands take `--map KEY=KEYS` (`CONCHULA_MAP`): pressing KEY presses the space-separated KEYS instead, and an empty KEYS ignores it. `--map ctrl+j=down --map q=` moves down with ctrl+j and ignores q; `spin` reads keys only with a map, and `session` reads its own from `CONCHULA_SESSION_MAP`; see [prompts](guides/prompts.md#mapping-keys).
- `format` also renders reStructuredText, man and mdoc pages and AsciiDoc in glamour's themes. It tells them from Markdown by content: roff requests with a `.TH` or `.Dd` make a man page; a `= Title` or attribute line at the start, or AsciiDoc block attributes, make AsciiDoc; directives, `..` comments, roles, `::` literal blocks or section underlines Markdown cannot write make reStructuredText. Anything else stays Markdown, and a Markdown heading or backtick fence keeps the weaker signals from switching. Links in reStructuredText and AsciiDoc show their text without the URL.
- `pager` moves with Kakoune's normal-mode keys on a buffer that cannot change: `hjkl`, words, `f`/`t`, `g` and `G` goto, `x`, `%`, text objects (`alt+i`, `alt+a`, `[`, `]`), counts, multiple selections, `s`/`S`/`alt+k` and `/`, `?`, `n`, `alt+n`, `N`, `*` search in Kakoune's regex dialect. `y` copies the selections, without the breaks wrapping adds or the indent of code blocks, to the clipboard (`wl-copy`, `xclip`, `xsel` or `pbcopy`, else OSC 52). The view follows the main cursor; `ctrl+f`/`ctrl+b`, `ctrl+d`/`ctrl+u`, `ctrl+e`/`ctrl+y` and `v` scroll it. `:` takes `wrap`, `raw`, `code ‹mode›`, `help`, `quit` or a line number; `tab` completes and the footer lists what fits.
- `pager` toggles soft wrapping with `ctrl+w` (`--no-soft-wrap` sets the start). Unwrapped lines stay whole, with line numbers pinned, and scroll sideways to the cursor.
- `pager` shows code lines wider than a rendered document's code block as `--code-blocks` says, and `alt+c` cycles: `wrap` cuts them into rows that keep the block's indent, `cut` ends them with `…`, `scroll` keeps them whole and scrolls the block sideways to the cursor, `box` does that in a box at most half the view tall. Search finds text in hidden parts.
- `pager` switches a rendered document to its source and back with `alt+r`, and shows every key and `:` command in a floating pane on `f1` (`f1`, `q` or esc closes it, `j`/`k` scroll it).
- `pager` reads the mouse: a click places the cursor, a drag selects, the wheel scrolls three lines, shift+wheel or a tilting wheel scrolls sideways (the code block under the pointer, or the text with wrapping off). Hold shift to select text with the terminal instead. The `match.` styles draw selections and the `match-highlight.` styles their cursors.
- `pager` opens the file its argument names, gunzipping `.gz` files such as man pages; an argument naming no file is shown as text.
- `pager` renders content that reads as a document (Markdown, reStructuredText, a man page or AsciiDoc) in the theme `CONCHULA_FORMAT_THEME` names (see [output](guides/output.md)), `pink` by default, wrapped to its width and reflowed on resize; search runs over the rendered text. Markdown counts when it shows a closed code fence, a table, or two kinds of other construct (headings, lists, links, emphasis, code spans). Text with escape sequences (such as `conchula format` output), HTML, scripts, JSON, diffs, source code, configuration and logs is shown as is.
- `edit` edits a file full screen with Kakoune's keys, in normal and insert mode. `ctrl+s` saves, `ctrl+q` quits, `ctrl+c` aborts and `f1` lists every key. A file that does not exist is created by the first save.
- `edit` asks before quitting with unsaved changes, and before saving over a file another program changed: `o` overwrites it, `r` takes the text on disk, which `u` undoes, and esc goes back. It has no `--timeout`, since that would drop unsaved text.
- `choose` and `filter` take `--quiet-empty` (`CONCHULA_CHOOSE_QUIET_EMPTY`, `CONCHULA_FILTER_QUIET_EMPTY`): leaving without a choice exits 1 without the "nothing selected" message.
- `choose`, `confirm`, `file`, `filter`, `input`, `table` and `write` take `--mouse` (`CONCHULA_CHOOSE_MOUSE` and so on). A click on an option or button answers right away, or marks the option when several are allowed; the button under the pointer lights up; the pointer turns into a hand over what a click picks and a text cursor over text, in terminals that support it; in `file` a click on a folder opens it, or picks it with `--directory`; a click in a text field places the cursor, and the wheel moves through lists and scrolls `write`. It is off by default, since the terminal's own selection and scrolling then need shift in most terminals.
- `write` and the shell prompt select text: shift with an arrow, home or end extends the selection (alt+shift or ctrl+shift by words, ctrl+shift+home/end to either end), alt+w copies it, ctrl+x cuts it, and typing, a paste, backspace or delete replace it. In the shell prompt, and in `write` with `--mouse`, the mouse selects too and letting go copies.
- `write` and the shell prompt undo with ctrl+z (or ctrl+_ or ctrl+/) and redo with ctrl+y (or alt+z). Typing undoes a word at a time, and in `write` so does what the external editor changed, as one step.
- The terminals of `shell`, `session` and `term` run on [vtutil](https://github.com/asekii-org/vtutil)'s emulator and [xpty](https://github.com/shpeckman/xpty)'s pseudo-terminals.
- `format` renders Markdown in glamour's themes but reads it with docutil: HTML blocks and inline HTML, link reference definitions, definition lists and footnotes show as plain text.
- Code is highlighted by tree-sitter grammars mapped onto chroma's token types, so some tokens get other colors than chroma's lexers give them; a language without an installed grammar is plain text.

## Development

```sh
make spec
```

Help pages, completion scripts, the man page, template results and Markdown in every bundled theme are checked against recorded fixtures in `spec/fixtures`, and so is the rendering of reStructuredText, man pages and AsciiDoc.

## License

MIT, see `LICENSE`. Portions are copyright Charmbracelet, Inc.; their notice is in `LICENSE.charmbracelet`.
