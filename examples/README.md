# Examples

Small scripts that show conchula's commands at work. Run them from anywhere with `conchula` on your `PATH`; the ones that
read keys need a terminal.

`make examples` builds conchula and lists the examples by their first comment line: mark some with `x`, press enter, and
they run in turn with the conchula from `bin/` first on `PATH`. [`run.sh`](run.sh) is that list, and runs with any conchula.

| Script                                 | Shows                                                                                                              |
|----------------------------------------|--------------------------------------------------------------------------------------------------------------------|
| [`banner.sh`](banner.sh)               | `style` boxes laid out side by side with `join`                                                                    |
| [`log.sh`](log.sh)                     | `log` levels, structured fields, time stamps and JSON lines                                                        |
| [`table.sh`](table.sh)                 | `table --print` for a CSV, then picking a row and returning one column                                             |
| [`spin.sh`](spin.sh)                   | `spin` around slow commands, passing their output or error through                                                 |
| [`commit.sh`](commit.sh)               | `choose`, `input`, `write`, `format` and `confirm` building a Conventional Commits message                         |
| [`pick-files.sh`](pick-files.sh)       | `filter --no-limit` over the files below the current directory, then `pager`                                       |
| [`notes.sh`](notes.sh)                 | `write` a Markdown note, preview it with `format` and `pager`, save it after `confirm`                             |
| [`flags.sh`](flags.sh)                 | `args` giving a script flags, subcommands and a help page                                                          |
| [`session-run.sh`](session-run.sh)     | `session run` around [`deploy.sh`](deploy.sh): its output in the log pane, its conchula commands in side panes     |
| [`deploy-panes.sh`](deploy-panes.sh)   | the same with titled boxes, padding, a gap and size limits in the layout                                           |
| [`session-start.sh`](session-start.sh) | `session start` and `stop` inside a bash script                                                                    |
| [`terminal.sh`](terminal.sh)           | a session with a shell in a `term` pane, and `conchula term` opening `less` in the log pane                        |
| [`shell-widgets.sh`](shell-widgets.sh) | `conchula shell` beside a chooser: commands typed in the shell draw in it, or in another pane with `CONCHULA_PANE` |
| [`events.sh`](events.sh)               | two choosers side by side, with `session emit` and `session events` reporting each answer as it comes              |
| [`session.fish`](session.fish)         | the same in fish: `conchula session start \| source`, and `conchula session stop` on every way out                 |
| [`multiplexer.sh`](multiplexer.sh)     | a small terminal multiplexer: shells side by side and in a tab, and new splits opened from any shell               |
| [`editor.cr`](editor.cr)               | the `Widgets::Editor` widget in a Crystal program: `crystal run examples/editor.cr -- FILE`                        |

In a session, `ctrl+space` starts a pane key: `h`/`j`/`k`/`l` move the focus, `z` zooms, `f` folds, `o` cycles, `H`/`J`/`K`/`L` resize. ctrl+c aborts
the focused pane's command.
