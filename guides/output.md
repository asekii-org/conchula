# Output

## style

```sh
conchula style --bold --foreground 212 "Release 1.4"
conchula style --border rounded --padding "0 2" --margin 1 --align center --width 40 "Release 1.4" "ready"
```

Colors are numbers from the 256-color palette or hex values like `"#ff5f87"`.

## join

Puts blocks of text next to or below each other. Quote the variables to keep their lines:

```bash
left=$(conchula style --border rounded --padding "1 2" "one")
right=$(conchula style --border rounded "two")
conchula join --horizontal --align bottom "$left" "$right"
```

## format

```sh
conchula format -- "# Changes" "- faster start" "- new pager"
conchula format < README.md
conchula format --type code --language ruby < tool.rb
conchula format --type emoji "done :tada:"
conchula format --type template "{--bold done} in $(printf %.1fs 1.25), {--foreground 212 \"all good\"}"
```

The default type renders Markdown, and also reStructuredText, man pages and AsciiDoc. A template styles each `{…}`
segment with the `style` flags in it and keeps the rest as text; write `\{` for a literal brace.
`CONCHULA_FORMAT_THEME` sets the theme: `ascii`, `charm-panther`, `charm-snow-leopard`, `dark`, `dracula`, `light`,
`notty`, `pink` (the default), `tokyo-night`, or the path of your own YAML or JSON theme file. Quote hex colors in YAML
(`color: "#ff60ff"`), since a bare `#` starts a comment. The
[bundled themes](https://github.com/asekii-org/calamus/tree/main/share/styles) are good starting points.

## table --print

```sh
conchula table --print --border rounded < servers.csv
```

Draws the table and exits, without asking for a row.

## log

```sh
conchula log --level info "Starting"
conchula log --time kitchen --level warn "Disk almost full"
conchula log --structured --level error "upload failed" host backup.local code 503
```

The last one prints `ERROR upload failed host=backup.local code=503`.

- `--structured` turns the words after the message into key and value pairs. Without it they are part of the message,
  also with `--formatter json`.
- `--format` takes a `printf` pattern as message. Arguments are text, so use `%s`: `conchula log --format "%s files" 3`.
- `--min-level warn` or `CONCHULA_LOG_LEVEL=warn` drops lower levels. `--file run.log` writes to a file.

## spin

```sh
conchula spin --title "Building" -- make
```

The command's output is hidden unless a flag asks for it:

| Flag                             | Shows                                   |
|----------------------------------|-----------------------------------------|
| `--show-output`                  | stdout and stderr                       |
| `--show-stdout`, `--show-stderr` | one of them                             |
| `--show-error`                   | the output, only when the command fails |

`spin` exits with the command's status, so a failure can be handled:

```bash
if ! conchula spin --title "Testing" --show-error -- make test; then
    conchula log --level error "tests failed"
    exit 1
fi
```

It runs a program, not shell code. For pipes and `&&`, use `sh -c`:

```sh
conchula spin --title "Packing" -- sh -c 'tar c src | gzip > src.tar.gz'
```
