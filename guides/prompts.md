# Prompts

Every prompt shows its keys at the bottom; `--no-show-help` hides them where the command has that flag.

## Using the mouse

```sh
conchula choose --mouse staging production
export CONCHULA_CONFIRM_MOUSE=true   # for every confirm in a script
```

| Prompt                                  | With `--mouse`                                                                                                                      |
|-----------------------------------------|-------------------------------------------------------------------------------------------------------------------------------------|
| `choose`, `filter`, `table`             | a click picks the option and submits, the wheel moves the highlight                                                                 |
| `file`                                  | a click on a file picks it and submits, a click on a folder opens it, or picks it with `--directory`; the wheel moves the highlight |
| `choose`, `filter` with several answers | a click marks the option, enter submits                                                                                             |
| `confirm`                               | a click on a button answers; the button under the pointer lights up                                                                 |
| `input`, `filter`                       | a click in the text places the cursor                                                                                               |
| `write`                                 | a click places the cursor, a drag selects and copies, the wheel scrolls                                                             |

A click counts when you let go on the option you pressed. While a prompt reads the mouse, hold shift to select text with
the terminal instead; most terminals support that. The pointer turns into a hand over what a click picks and a text
cursor over text, in terminals that let programs set its shape. In a [session](sessions.md) pane, prompts take clicks without the flag.

## Mapping keys

`--map KEY=KEYS` presses KEYS in place of KEY, for one run. KEYS is a space-separated list of key names, pressed in order;
an empty list ignores KEY. Repeat the flag, or put entries separated by commas in `CONCHULA_MAP` to map keys for every
command that reads it.

```sh
conchula choose --map ctrl+j=down --map ctrl+k=up staging production
conchula pager --map "W=: w r a p enter" notes.md   # W runs :wrap
export CONCHULA_MAP="ctrl+j=down,ctrl+k=up,q="       # and q does nothing
```

Key names are what the help lines show: a character (`a`, `G`, `/`), or a name such as `enter`, `esc`, `tab`, `space`,
`backspace`, `up`, `pgdown`, `home` or `f1`, with any of `ctrl+`, `alt+`, `super+` and `shift+` in front (`ctrl+j`,
`alt+<`, `shift+tab`). `shift+g` is the same key as `G`, and `ctrl+i`, `ctrl+m` and `ctrl+[` are `tab`, `enter` and `esc`, which most terminals cannot tell them from. Mapped keys are not mapped again, so `j=k` and `k=j` swap the
two. Every command that reads keys takes the flag; in `term` it changes the keys the program gets, and `spin` reads keys
only with a map, so `--map q=ctrl+c` lets q cancel it. A [session](sessions.md#keys) takes its own map. A key a
terminal does not report, such as `shift+enter` in many terminals, cannot be mapped; neither can `,`, which separates
entries.

## choose: pick from a short list

```sh
conchula choose --header "Environment" staging production
printf '%s\n' red green blue | conchula choose --no-limit --header "Colors"
```

| Flag                      | Effect                                                        |
|---------------------------|---------------------------------------------------------------|
| `--limit 3`, `--no-limit` | allow several answers, marked with space or `x`               |
| `--selected a,b`          | start with these marked, `*` marks all                        |
| `--ordered`               | print answers in the order they were picked                   |
| `--select-if-one`         | return a single option without asking                         |
| `--label-delimiter :`     | show `label` and print `value` for options like `label:value` |

```sh
conchula choose --label-delimiter : "Production:prod-eu-1" "Staging:stage-eu-1"
```

## filter: search a long list

```sh
git log --oneline | conchula filter --height 15 --placeholder "Commit"
conchula filter --no-limit
```

Without input, `filter` lists the files below the current directory. Tab marks an entry. `--no-fuzzy` matches exact text,
`--no-strict` also accepts text that matches no entry, `--value` starts with a search, `--reverse` puts the prompt at the bottom.

## confirm: yes or no

```sh
conchula confirm "Commit?" && git commit
conchula confirm "Discard changes?" --affirmative "Discard" --negative "Keep" --default=false
```

The answer is the exit status: 0 for yes, 1 for no. `--show-output` also prints it.

## input: one line

```sh
conchula input --header "Email" --placeholder "you@example.com"
token=$(conchula input --password --header "Token")
conchula input --value "$(git config user.name)"
```

Input is limited to 400 characters; `--char-limit 0` removes the limit.

## write: several lines

```sh
conchula write --header "Release notes" --height 10 --show-line-numbers > notes.md
```

| Key                            | Action                       |
|--------------------------------|------------------------------|
| enter                          | submit                       |
| shift+enter, alt+enter, ctrl+j | new line                     |
| ctrl+e                         | open the text in your editor |
| shift+arrows                   | select                       |
| alt+w, ctrl+x                  | copy, cut                    |
| ctrl+z, ctrl+y                 | undo, redo                   |

## file: pick a file

```sh
conchula file ~/projects
conchula file --directory --all .
```

`--directory` allows folders as answers, `--all` shows hidden files.

## table: pick a row

```sh
conchula table --file servers.csv --return-column 1
```

The first row is the header unless `--columns` names the columns. `--return-column` prints one column, counted from 1;
without it, the whole row is printed. `--separator` sets the delimiter. For a table that is only shown, see
[Output](output.md#table---print).
