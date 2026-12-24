# Prompts

Every prompt shows its keys at the bottom; `--no-show-help` hides them where the command has that flag.

## choose: pick from a short list

```sh
conchula choose --header "Environment" staging production
printf '%s\n' red green blue | conchula choose --no-limit --header "Colors"
```

| Flag | Effect |
| --- | --- |
| `--limit 3`, `--no-limit` | allow several answers, marked with space or `x` |
| `--selected a,b` | start with these marked, `*` marks all |
| `--ordered` | print answers in the order they were picked |
| `--select-if-one` | return a single option without asking |
| `--label-delimiter :` | show `label` and print `value` for options like `label:value` |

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

| Key | Action |
| --- | --- |
| enter, ctrl+d | submit |
| ctrl+j | new line |
| ctrl+e | open the text in your editor |
| shift+arrows | select |
| alt+w, ctrl+x | copy, cut |
| ctrl+z, ctrl+y | undo, redo |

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
