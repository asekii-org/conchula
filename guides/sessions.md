# Sessions

In a session, a script's output scrolls in one pane while its prompts, spinners and shells run in others.

## Run a script in a session

```sh
conchula session run --layout 'row(log, column(menu:8, info):40%)' -- ./deploy.sh
```

In `deploy.sh`, `CONCHULA_PANE` says where a conchula command draws. Everything else the script prints goes to the `log` pane:

```bash
env=$(CONCHULA_PANE=menu conchula choose --header "Environment" staging production)
echo "Deploying to $env"
CONCHULA_PANE=info conchula spin --title "Uploading" -- sleep 2
```

Without `CONCHULA_PANE`, a command uses the focused pane. A command typed in a `conchula shell` or `conchula term` draws
inside that program instead; set `CONCHULA_PANE` to another pane to open it there. When the script ends, its log is
printed to the terminal and `conchula session run` exits with its status.

## Layouts

| Part                                       | Meaning                                              |
|--------------------------------------------|------------------------------------------------------|
| `row(a, b)`                                | side by side                                         |
| `column(a, b)`                             | below each other                                     |
| `stack(a, b)`                              | one at a time, under tabs or between title rows      |
| `box(a)`                                   | a border around one pane or layout                   |
| `a:30`, `a:40%`, `a:2fr`                   | size in cells, in percent, or as a share             |
| `a:40%:20..60`, `a:1fr:20..`, `a:1fr:..60` | the same with a smallest and a largest size in cells |

`log` is the pane for output. A pane whose name starts with `term` runs your shell. Other names are yours to choose; a
`CONCHULA_PANE` that the layout does not have opens a new pane next to the focused one, and closes with its command.

Options follow the panes inside the parentheses:

| Option                       | Where                  | Meaning                                                                                             |
|------------------------------|------------------------|-----------------------------------------------------------------------------------------------------|
| `border=rounded`             | `box`, `row`, `column` | border: `rounded`, `thick`, `normal`, `double`, `hidden` or `none`; a `box` starts out `rounded`    |
| `title="Deploy"`             | `box`, `row`, `column` | text on the top edge, with round ends; needs a border                                               |
| `padding=1`, `padding="0 1"` | `box`, `row`, `column` | blank cells inside the border, in the order `--padding` takes them                                  |
| `gap=1`                      | `row`, `column`        | blank cells between panes in place of the line; `gap=0` makes them touch                            |
| `titles=rows`                | `stack`                | a row for each title, with the open pane below its own; `tabs`, the default, puts them side by side |

Titles have round ends made of powerline symbols, so the terminal needs a font that has them, such as a Nerd Font.

```bash
conchula session run --layout 'row(log, box(menu, title="Deploy", padding="0 1"):40%:20..60, gap=1)' -- ./deploy.sh
```

When the smallest sizes do not all fit, the panes listed first get theirs.

`--border.foreground`, `--border.background` and text styles such as `--border.bold` style the borders and the lines between panes, as does `CONCHULA_SESSION_BORDER_FOREGROUND`. `CONCHULA_SESSION_LAYOUT` sets the default layout.

## Start a session inside a script

Bash:

```bash
eval "$(conchula session start --layout 'row(log, side:40%)')"
echo "Collecting" > "$CONCHULA_SESSION_LOG"
answer=$(CONCHULA_PANE=side conchula input --header "Tag")
conchula session stop
echo "Tagged $answer"
```

`start` sets an `EXIT` trap, which replaces one set earlier.

Fish:

```fish
conchula session start --layout 'row(log, side:40%)' | source
# …
conchula session stop
```

Fish has no such trap: call `conchula session stop` on every way out.

## Keys

Press `ctrl+space`, then:

| Key                     | Action                                                   |
|-------------------------|----------------------------------------------------------|
| `h` `j` `k` `l`, arrows | move to a pane                                           |
| `o`                     | next pane                                                |
| `n` `p`                 | next, previous pane of a stack                           |
| `z`                     | zoom                                                     |
| `f`                     | fold to a title row                                      |
| `F`                     | unfold every pane                                        |
| `H` `J` `K` `L`         | move the divider beside the pane left, down, up or right |
| `x`                     | close                                                    |

After `ctrl+space` the bottom line lists the keys that apply, until you press one. esc or a click cancels.

Dragging a divider with the mouse moves it too; the pointer shows a resize arrow over one.

`--map KEY=KEYS` on `session run` and `session start`, or `CONCHULA_SESSION_MAP`, maps keys for the whole screen, as
[prompts](prompts.md#mapping-keys) describes: `--map ctrl+a=ctrl+space` makes ctrl+a the prefix. The commands in the
panes get the mapped keys and apply their own `--map` or `CONCHULA_MAP` after that.

A folded pane keeps running and gives its room to the other panes of its `column`. Moving to it or clicking its title
unfolds it. In a `row` inside a `column` the whole row folds, and the last open pane of a column stays open.

Clicking focuses a pane, the wheel scrolls it and a drag selects and copies. Hold alt to drag in a pane whose program
uses the mouse. Prompts in a pane take clicks without `--mouse`, and the click that focuses the pane counts: clicking an
option there answers right away. ctrl+c aborts the conchula command in the focused pane, or interrupts the script when there is none; in a
terminal pane it goes to the program there.

## Terminal panes

`conchula term` runs a program on a terminal in a pane, or your shell when no program is given:

```sh
CONCHULA_PANE=log conchula term -- less CHANGELOG.md
```

It exits with the program's status.

## Events

Commands in a session can tell each other what happened. `conchula session emit NAME [DATA]` sends an event, and
`conchula session events` prints events as they come, one `NAME DATA` line each:

```bash
CONCHULA_PANE=editor conchula session events saved --count 1   # waits for the next save
conchula session emit saved notes.md
```

A script can react to several panes this way, in whatever order they finish:

```bash
conchula session events size color --count 2 | while read -r name answer; do
    echo "$name: $answer"
done
```

- Give names to `events` to get only those; without names it prints all of them.
- `--count` ends it after that many events, `--timeout` with status 124 after that long.
- An event nobody listens for is kept for the first listener that asks for it, so a listener may start late. The session
  keeps the last 256.
- The name is one word and the data one line.
- Without `--count`, `events` runs until the session ends. In the background it keeps a bare `wait` from returning, so
  give it a count or `kill` it.

## A small multiplexer

[`examples/multiplexer.sh`](https://github.com/asekii-org/conchula/blob/main/examples/multiplexer.sh) builds one from
these parts: two shells side by side, a third in a tab, and `$MUX` to split off more from any of them. `conchula session
stop` ends it.

A session cannot be detached or run inside another session.
