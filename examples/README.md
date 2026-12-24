# Examples

Small scripts that show gum's commands at work. Run them from anywhere with `gum` on your `PATH`; the ones that
read keys need a terminal.

`make examples` builds gum and lists the examples by their first comment line: mark some with `x`, press enter, and
they run in turn with the gum from `bin/` first on `PATH`. [`run.sh`](run.sh) is that list, and runs with any gum.

| Script | Shows |
|---|---|
| [`banner.sh`](banner.sh) | `style` boxes laid out side by side with `join` |
| [`log.sh`](log.sh) | `log` levels, structured fields, time stamps and JSON lines |
| [`table.sh`](table.sh) | `table --print` for a CSV, then picking a row and returning one column |
| [`spin.sh`](spin.sh) | `spin` around slow commands, passing their output or error through |
| [`commit.sh`](commit.sh) | `choose`, `input`, `write`, `format` and `confirm` building a Conventional Commits message |
| [`pick-files.sh`](pick-files.sh) | `filter --no-limit` over the files below the current directory, then `pager` |
| [`notes.sh`](notes.sh) | `write` a Markdown note, preview it with `format` and `pager`, save it after `confirm` |
| [`session-run.sh`](session-run.sh) | `session run` around [`deploy.sh`](deploy.sh): its output in the log pane, its gum commands in side panes |
| [`session-start.sh`](session-start.sh) | `session start` and `stop` inside a bash script |
| [`terminal.sh`](terminal.sh) | a session with a shell in a `term` pane, and `gum term` opening `less` in the log pane |
| [`session.fish`](session.fish) | the same in fish: `gum session start \| source`, and `gum session stop` on every way out |
| [`multiplexer.sh`](multiplexer.sh) | a small terminal multiplexer: shells side by side and in a tab, and new splits opened from any shell |

In a session, `ctrl+space` starts a pane key: `h`/`j`/`k`/`l` move the focus, `z` zooms, `o` cycles. ctrl+c aborts
the focused pane's command.
