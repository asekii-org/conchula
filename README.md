# gum (Crystal)

A Crystal port of [charmbracelet/gum](https://github.com/charmbracelet/gum) v2.0.2: a tool for glamorous shell scripts.

The binary is `gum`. Commands, flags, `GUM_*` environment variables, output, key bindings and exit codes follow gum v2.0.2. The port's output is compared byte for byte with the Go binary, except Markdown, which matches per styled character: the escape sequences may split runs of text differently.

## Build

```sh
shards install
make install        # bin/gum into ~/.local/bin, with bash, zsh and fish completions and the man page
```

`make install PREFIX=/usr/local` installs elsewhere; `make uninstall` takes the same `PREFIX`. `make spec` runs the specs.

Needs Crystal 1.23 or later. `format` parses Markdown with the `docutil` shard and highlights code with tree-sitter grammars through the `treesitter` shard.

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
| `pager` | Scroll through a file (`gum pager README.md`, `.gz` too); documents are rendered |
| `spin` | Display spinner while running a command |
| `style` | Apply coloring, borders, spacing to text |
| `table` | Render a table of data |
| `write` | Prompt for long-form text |
| `log` | Log messages to output |
| `version-check` | Semver check current gum version |
| `completion bash\|zsh\|fish` | Print a shell completion script (hidden) |
| `man` | Print the roff man page (hidden) |

Results go to stdout, the interface to stderr, and keys are read from `/dev/tty` when stdin is piped. Ctrl+C exits with status 130, `--timeout` with 124, errors with 1, flag errors with 80.

```sh
TYPE=$(gum choose fix feat docs)
SCOPE=$(gum input --placeholder scope)
gum confirm "Commit?" && git commit -m "$TYPE($SCOPE): $(gum write)"
gum format -t template '{{ Bold "done" }} in {{ printf "%.1fs" 1.25 }}'
```

## Differences from gum

- `gum --version` prints the port's version; `version-check` compares against gum 2.0.2, the version the port follows.
- `format -t template` runs a port of Go's `text/template` without data, so field access on `.` yields `<no value>` as in gum; complex number constants are not supported.
- The interactive `table` shows its rows, where gum 2.0.2 renders an empty viewport.
- `format` also renders reStructuredText, man and mdoc pages and AsciiDoc in glamour's themes. It tells them from Markdown by content: roff requests with a `.TH` or `.Dd` make a man page; a `= Title` or attribute line at the start, or AsciiDoc block attributes, make AsciiDoc; directives, `..` comments, roles, `::` literal blocks or section underlines Markdown cannot write make reStructuredText. Anything else stays Markdown, and a Markdown heading or backtick fence keeps the weaker signals from switching. Links in reStructuredText and AsciiDoc show their text without the URL.
- `pager` moves with Kakoune's normal-mode keys on a buffer that cannot change: `hjkl`, words, `f`/`t`, `g` and `G` goto, `x`, `%`, text objects (`alt+i`, `alt+a`, `[`, `]`), counts, multiple selections, `s`/`S`/`alt+k` and `/`, `?`, `n`, `alt+n`, `N`, `*` search in Kakoune's regex dialect. `y` copies the selections, without the breaks wrapping adds or the indent of code blocks, to the clipboard (`wl-copy`, `xclip`, `xsel` or `pbcopy`, else OSC 52). The view follows the main cursor; `ctrl+f`/`ctrl+b`, `ctrl+d`/`ctrl+u`, `ctrl+e`/`ctrl+y` and `v` scroll it. `:` takes `wrap`, `raw`, `code ‹mode›`, `help`, `q` or a line number. gum 2.0.2 only scrolls and searches.
- `pager` toggles soft wrapping with `ctrl+w` (`--no-soft-wrap` sets the start). Unwrapped lines stay whole, with line numbers pinned, and scroll sideways to the cursor. gum 2.0.2 has no toggle and re-wraps lines in its no-wrap mode.
- `pager` shows code lines wider than a rendered document's code block as `--code-blocks` says, and `alt+c` cycles: `wrap` cuts them into rows that keep the block's indent, `cut` ends them with `…`, `scroll` keeps them whole and scrolls the block sideways to the cursor, `box` does that in a box at most half the view tall. Search finds text in hidden parts. gum 2.0.2 wraps code with the prose around it, losing the indent.
- `pager` switches a rendered document to its source and back with `alt+r`, and shows every key in a floating pane on `f1` (`f1`, `q` or esc closes it, `j`/`k` scroll it). Its footer stays in place after toggling and searching, where gum 2.0.2 pushes it off screen.
- `pager` reads the mouse: a click places the cursor, a drag selects, the wheel scrolls three lines, shift+wheel or a tilting wheel scrolls sideways (the code block under the pointer, or the text with wrapping off). Hold shift to select text with the terminal instead. The `match.` styles draw selections and the `match-highlight.` styles their cursors.
- `pager` opens the file its argument names, gunzipping `.gz` files such as man pages; an argument naming no file is shown as text, as in gum.
- `pager` renders content that reads as a document (Markdown, reStructuredText, a man page or AsciiDoc) in the theme `GUM_FORMAT_THEME` names, `pink` by default, wrapped to its width and reflowed on resize; search runs over the rendered text. Markdown counts when it shows a closed code fence, a table, or two kinds of other construct (headings, lists, links, emphasis, code spans). Text with escape sequences (such as `gum format` output), HTML, scripts, JSON, diffs, source code, configuration and logs is shown as is.
- `format` renders Markdown in glamour's themes but reads it with docutil: HTML blocks and inline HTML, link reference definitions, definition lists and footnotes show as plain text.
- Code is highlighted by tree-sitter grammars mapped onto chroma's token types, so some tokens get other colors than chroma's lexers give them; a language without an installed grammar is plain text.

## Development

```sh
crystal spec
```

Help pages, completion scripts, the man page, template results and Markdown in every bundled theme are checked against fixtures captured from gum 2.0.2. reStructuredText, man and AsciiDoc rendering, which gum lacks, are checked against the port's own output in `spec/fixtures/formats`.

## License

MIT. The port follows gum's design and text; gum's copyright notice is in `LICENSE.gum`.
