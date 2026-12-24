# Sessions

In a session, a script's output scrolls in one pane while its prompts, spinners and shells run in others.

## Run a script in a session

```sh
gum session run --layout 'row(log, column(menu:8, info):40%)' -- ./deploy.sh
```

In `deploy.sh`, `GUM_PANE` says where a gum command draws. Everything else the script prints goes to the `log` pane:

```bash
env=$(GUM_PANE=menu gum choose --header "Environment" staging production)
echo "Deploying to $env"
GUM_PANE=info gum spin --title "Uploading" -- sleep 2
```

Without `GUM_PANE`, a command uses the focused pane. When the script ends, its log is printed to the terminal and
`gum session run` exits with its status.

## Layouts

| Part | Meaning |
| --- | --- |
| `row(a, b)` | side by side |
| `column(a, b)` | below each other |
| `stack(a, b)` | tabs |
| `a:30`, `a:40%`, `a:2fr` | size in cells, in percent, or as a share |

`log` is the pane for output. A pane whose name starts with `term` runs your shell. Other names are yours to choose; a
`GUM_PANE` that the layout does not have opens a new pane next to the focused one, and closes with its command.

`GUM_SESSION_LAYOUT` sets the default layout.

## Start a session inside a script

Bash:

```bash
eval "$(gum session start --layout 'row(log, side:40%)')"
echo "Collecting" > "$GUM_SESSION_LOG"
answer=$(GUM_PANE=side gum input --header "Tag")
gum session stop
echo "Tagged $answer"
```

`start` sets an `EXIT` trap, which replaces one set earlier.

Fish:

```fish
gum session start --layout 'row(log, side:40%)' | source
# …
gum session stop
```

Fish has no such trap: call `gum session stop` on every way out.

## Keys

Press `ctrl+space`, then:

| Key | Action |
| --- | --- |
| `h` `j` `k` `l`, arrows | move to a pane |
| `o` | next pane |
| `n` `p` | next, previous tab |
| `z` | zoom |
| `x` | close |

Clicking focuses a pane, the wheel scrolls it and a drag selects and copies. Hold alt to drag in a pane whose program
uses the mouse. ctrl+c aborts the gum command in the focused pane, or interrupts the script when there is none; in a
terminal pane it goes to the program there.

## Terminal panes

`gum term` runs a program on a terminal in a pane, or your shell when no program is given:

```sh
GUM_PANE=log gum term -- less CHANGELOG.md
```

It exits with the program's status.

## A small multiplexer

[`examples/multiplexer.sh`](https://github.com/shpeckman/gum-cr/blob/main/examples/multiplexer.sh) builds one from
these parts: two shells side by side, a third in a tab, and `$MUX` to split off more from any of them. `gum session
stop` ends it.

A session cannot be detached or run inside another session.
