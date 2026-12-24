# conchula (Crystal)

A tool for glamorous shell scripts, in Crystal. It began as a port of [charmbracelet/gum](https://github.com/charmbracelet/gum) v2.0.2 and adds sessions of panes, a shell, terminal panes and more document formats. The name is Latin for "little shell".

The binary is `conchula`; `gum` is installed as an alias. Commands, flags, `CONCHULA_*` environment variables, output, key bindings and exit codes follow gum v2.0.2. The port's output is compared byte for byte with the Go binary, except Markdown, which matches per styled character: the escape sequences may split runs of text differently.

### Coming from gum

Scripts written for gum keep working:

- `gum` runs `conchula`, and has completions and a man page.
- A `GUM_*` variable is read when the `CONCHULA_*` one is not set.
- A session sets `GUM_SESSION` and `GUM_SESSION_LOG` beside `CONCHULA_SESSION` and `CONCHULA_SESSION_LOG`. To run a command outside the session, clear both `CONCHULA_SESSION` and `GUM_SESSION`.
- `conchula shell` goes on with the history in `gum/shell_history` until there is one in `conchula/shell_history`.

Crystal code that requires the shard has to change `require "gum"` to `require "conchula"` and `Gum` to `Conchula`.

`make install` replaces a `gum` already in the same `PREFIX`.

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

Needs Crystal 1.23 or later. `format` parses Markdown with the `docutil` shard and highlights code with tree-sitter grammars through the `treesitter` shard; `pager` and `shell` move through text with the `calamus` shard.

## Commands

| Command | Does |
|---|---|
| `choose` | Choose an option from a list of choices |
| `confirm` | Ask a user to confirm an action |
| `file` | Pick a file from a folder |
| `filter` | Filter items from a list |
| `format` | Format markdown (or reStructuredText, man pages, AsciiDoc), code, emoji shortcodes or a Go template |
| `input` | Prompt for some input |
| `join` | Join text vertically or horizontally |
| `pager` | Scroll through a file (`conchula pager README.md`, `.gz` too); documents are rendered |
| `session run\|start\|stop` | Show the conchula commands of a script in panes, beside its output |
| `shell` | Run commands from a prompt line with their output in a pager |
| `spin` | Display spinner while running a command |
| `term` | Run a program on a terminal in conchula's screen or a session pane (`conchula term -- htop`) |
| `style` | Apply coloring, borders, spacing to text |
| `table` | Render a table of data |
| `write` | Prompt for long-form text |
| `log` | Log messages to output |
| `version-check` | Semver check current gum version |
| `completion bash\|zsh\|fish` | Print a shell completion script (hidden) |
| `man` | Print the roff man page (hidden) |

Results go to stdout, the interface to stderr, and keys are read from `/dev/tty` when stdin is piped. Ctrl+C exits with status 130, `--timeout` with 124, errors with 1, flag errors with 80.

```sh
TYPE=$(conchula choose fix feat docs)
SCOPE=$(conchula input --placeholder scope)
conchula confirm "Commit?" && git commit -m "$TYPE($SCOPE): $(conchula write)"
conchula format -t template '{{ Bold "done" }} in {{ printf "%.1fs" 1.25 }}'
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

- A layout nests `row(…)`, `column(…)` and `stack(…)` (tabs) around pane names. A size after `:` is a cell count, a percentage, or `Nfr` for a weighted share of the rest. A pane named by `CONCHULA_PANE` but missing from the layout opens beside the focused pane and closes when its command ends; two commands for one pane take turns.
- `ctrl+space` starts a pane key: `h`/`j`/`k`/`l` or arrows move focus, `o` cycles, `z` zooms, `x` closes, `n`/`p` switch tabs. A click focuses a pane.
- ctrl+c aborts the conchula command of the focused pane (status 130), or interrupts the script when the pane runs none. A session started with `start` ends with `stop` or with the shell that started it.
- A command that only draws, such as `spin`, leaves the focus where it is. The log terminal takes the log pane's size.
- Inside a session, `conchula` sends its arguments, pane, working directory, environment and its stdin, stdout and stderr over the session socket, and the server runs the command in a pane; `conchula` exits with its status. Calling `conchula-service` directly skips the session.
- A pane whose name starts with `term` runs `$SHELL` on a terminal while no conchula command uses it, so `row(log, term:50%)` puts a shell beside the log; the conchula commands run there draw in the session's panes. ctrl+c goes to the shell.
- `conchula term -- htop` runs a program on a terminal in its pane, as `conchula term` without a session does on the whole screen, and exits with its status. A command that hands over the terminal, such as `write` opening `$EDITOR`, runs that program on a terminal in its pane too.
- In a terminal, wherever it runs, a drag selects text, a double click a word and a triple click a line; letting go copies the selection to the clipboard (`wl-copy`, `xclip`, `xsel` or `pbcopy`, else OSC 52). A program that reads the mouse gets it instead, unless alt is held. The wheel scrolls the history, a key goes back to the bottom.

### Shell

`conchula shell` runs each command line from a prompt in `$SHELL` on a pseudo-terminal and shows it as a block in a pager above the prompt, in one box (`--border`, `rounded` by default; `none` drops it) whose top edge shows the working directory and whose bottom edge the keys.

- **Blocks.** A header shows ✓, ✗ or ⋯ (running), `#n`, the exit code or signal, how long it took and the command; the output follows, colours kept. Output longer than `--block-height` lines (15, `0` for no box) sits in a box that shows its end and scrolls. `--fold auto` (the default) boxes output but shows a failed command's whole, `all` boxes every block and `none` none.
- **Prompt.** It grows to `--max-lines` lines (10). Enter runs the text, or goes on to a new line while it reads as unfinished (a trailing `\`, `|` or `&&`, an open quote, bracket, `if`, loop, `case`, `{` or heredoc); enter on an empty last line runs it as it is. alt+enter or ctrl+j adds a line, ctrl+w toggles wrapping, shift with the arrows, home or end (and alt+shift for words) selects, as do a drag, a double click and a triple click, `up`/`down` on the first or last line walk the history in `$XDG_STATE_HOME/conchula/shell_history`, and ctrl+r brings back the latest entry holding the text typed so far (again for older ones, esc for the text). alt+up/alt+down and shift+pgup/shift+pgdown move through the output, ctrl+o folds the last block, ctrl+c interrupts the running command, and ctrl+d on an empty prompt quits.
- **Output.** esc moves there; the pager's keys work, and `ctrl+n`/`ctrl+p` move between commands, `o` folds one (box, whole, header only), `O` folds all, `r` runs it again, `R` puts it in the prompt, `d` drops it, and `alt+i o`/`alt+a o` select a command's output or all of it. `i`, `a` or esc go back to the prompt and `q` quits. A click on a header folds the block, a double click puts its command in the prompt.
- **Commands.** `/` on an empty prompt takes a command instead (`//` types a `/`): `fold [box|full|header] [n|all]`, `clear`, `drop [n]`, `rerun [n]`, `recall [n]`, `history [text]`, `help`, `quit` and the pager's `wrap`. `n` is the `#n` a header shows; without one a command acts on the block at the output's cursor, or the last block from the prompt. `tab` completes, the hint line lists what fits, `up`/`down` walk the commands taken, and backspace on an empty line or esc go back. While a command runs, `/` goes to it as input. The output's `:` prompt takes the same commands.
- **Builtins.** `cd`, `export` and `unset` are built in; `clear`, `history` and `exit` run as programs. A line starting with `!` runs on a terminal in place of the output, for editors, pagers, `top` and other conchula commands; its block keeps the text the terminal showed last. `ctrl+space j` moves to the prompt while it runs and `ctrl+space k` back.
- **Limits.** A block keeps colours, `\r` progress lines and backspaces; output that moves the cursor needs a `!` line.

### Examples

[`examples/`](examples/) holds small scripts for each command and for sessions, in bash and fish. `make examples` lets you pick
some from a list and runs them with the conchula you just built.

### Guides

[`guides/`](guides/README.md) explains conchula by topic: first steps, scripting, prompts, output, styling, sessions, and the
shell and pager.

## Differences from gum

- `conchula --version` prints the port's version; `version-check` compares against gum 2.0.2, the version the port follows.
- `format -t template` runs a port of Go's `text/template` without data, so field access on `.` yields `<no value>` as in gum; complex number constants are not supported.
- The interactive `table` shows its rows, where gum 2.0.2 renders an empty viewport.
- `format` also renders reStructuredText, man and mdoc pages and AsciiDoc in glamour's themes. It tells them from Markdown by content: roff requests with a `.TH` or `.Dd` make a man page; a `= Title` or attribute line at the start, or AsciiDoc block attributes, make AsciiDoc; directives, `..` comments, roles, `::` literal blocks or section underlines Markdown cannot write make reStructuredText. Anything else stays Markdown, and a Markdown heading or backtick fence keeps the weaker signals from switching. Links in reStructuredText and AsciiDoc show their text without the URL.
- `pager` moves with Kakoune's normal-mode keys on a buffer that cannot change: `hjkl`, words, `f`/`t`, `g` and `G` goto, `x`, `%`, text objects (`alt+i`, `alt+a`, `[`, `]`), counts, multiple selections, `s`/`S`/`alt+k` and `/`, `?`, `n`, `alt+n`, `N`, `*` search in Kakoune's regex dialect. `y` copies the selections, without the breaks wrapping adds or the indent of code blocks, to the clipboard (`wl-copy`, `xclip`, `xsel` or `pbcopy`, else OSC 52). The view follows the main cursor; `ctrl+f`/`ctrl+b`, `ctrl+d`/`ctrl+u`, `ctrl+e`/`ctrl+y` and `v` scroll it. `:` takes `wrap`, `raw`, `code ‹mode›`, `help`, `quit` or a line number; `tab` completes and the footer lists what fits. gum 2.0.2 only scrolls and searches.
- `pager` toggles soft wrapping with `ctrl+w` (`--no-soft-wrap` sets the start). Unwrapped lines stay whole, with line numbers pinned, and scroll sideways to the cursor. gum 2.0.2 has no toggle and re-wraps lines in its no-wrap mode.
- `pager` shows code lines wider than a rendered document's code block as `--code-blocks` says, and `alt+c` cycles: `wrap` cuts them into rows that keep the block's indent, `cut` ends them with `…`, `scroll` keeps them whole and scrolls the block sideways to the cursor, `box` does that in a box at most half the view tall. Search finds text in hidden parts. gum 2.0.2 wraps code with the prose around it, losing the indent.
- `pager` switches a rendered document to its source and back with `alt+r`, and shows every key and `:` command in a floating pane on `f1` (`f1`, `q` or esc closes it, `j`/`k` scroll it). Its footer stays in place after toggling and searching, where gum 2.0.2 pushes it off screen.
- `pager` reads the mouse: a click places the cursor, a drag selects, the wheel scrolls three lines, shift+wheel or a tilting wheel scrolls sideways (the code block under the pointer, or the text with wrapping off). Hold shift to select text with the terminal instead. The `match.` styles draw selections and the `match-highlight.` styles their cursors.
- `pager` opens the file its argument names, gunzipping `.gz` files such as man pages; an argument naming no file is shown as text, as in gum.
- `pager` renders content that reads as a document (Markdown, reStructuredText, a man page or AsciiDoc) in the theme `CONCHULA_FORMAT_THEME` names, `pink` by default, wrapped to its width and reflowed on resize; search runs over the rendered text. Markdown counts when it shows a closed code fence, a table, or two kinds of other construct (headings, lists, links, emphasis, code spans). Text with escape sequences (such as `conchula format` output), HTML, scripts, JSON, diffs, source code, configuration and logs is shown as is.
- `choose` and `filter` take `--quiet-empty` (`CONCHULA_CHOOSE_QUIET_EMPTY`, `CONCHULA_FILTER_QUIET_EMPTY`): leaving without a choice exits 1 without the "nothing selected" message. It comes from gum's main branch, after 2.0.2.
- `write` and the shell prompt select text: shift with an arrow, home or end extends the selection (alt+shift or ctrl+shift by words, ctrl+shift+home/end to either end), alt+w copies it, ctrl+x cuts it, and typing, a paste, backspace or delete replace it. In the shell prompt the mouse selects too and letting go copies; `write` draws inline, where gum does not read the mouse. gum 2.0.2 has no selection.
- `write` and the shell prompt undo with ctrl+z (or ctrl+_) and redo with ctrl+y (or alt+z). Typing undoes a word at a time, and in `write` so does what the external editor changed, as one step. gum 2.0.2 has no undo.
- `shell`, `session` and `term` are new; gum 2.0.2 runs one command on the whole terminal at a time. The terminals run on [tesserula](https://github.com/asekii-org/tesserula)'s emulator and [xpty](https://github.com/shpeckman/xpty)'s pseudo-terminals.
- `format` renders Markdown in glamour's themes but reads it with docutil: HTML blocks and inline HTML, link reference definitions, definition lists and footnotes show as plain text.
- Code is highlighted by tree-sitter grammars mapped onto chroma's token types, so some tokens get other colors than chroma's lexers give them; a language without an installed grammar is plain text.

## Development

```sh
make spec
```

Help pages, completion scripts, the man page, template results and Markdown in every bundled theme are checked against fixtures captured from gum 2.0.2. reStructuredText, man and AsciiDoc rendering, which gum lacks, are checked against the port's own output in `spec/fixtures/formats`.

## License

MIT. The port follows gum's design and text; gum's copyright notice is in `LICENSE.gum`.
