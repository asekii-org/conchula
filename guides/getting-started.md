# Getting started

## Install

Download the `.run` file of the [latest release](https://github.com/shpeckman/gum-cr/releases/latest) and run it:

```sh
sh ./gum-VERSION.run --prefix ~/.local
```

Or build it from a checkout, which needs Crystal 1.23 or later (the [README](https://github.com/shpeckman/gum-cr#build)
lists the rest):

```sh
make install PREFIX=~/.local
```

Either way two programs are installed, `gum` and `gum-service`. Keep them in the same folder: `gum` runs the other.
Check that `gum` is on your `PATH`:

```sh
gum --version
```

## A first script

```bash
#!/usr/bin/env bash
set -euo pipefail

name=$(gum input --header "Project name" --placeholder "my-app")
kind=$(gum choose --header "Kind" library program)

gum confirm "Create $kind $name?" || exit 0

gum spin --title "Creating $name" -- mkdir -p "$name"
gum style --border rounded --padding "0 2" "Created $kind $name"
```

Each prompt draws on stderr and prints only its answer to stdout, so `$(…)` captures the answer alone.
`set -e` ends the script when a prompt is aborted with ctrl+c. [Scripting](scripting.md) covers this in detail.

## Completions and the man page

`make install` installs both. To write them yourself:

```sh
gum completion bash > ~/.local/share/bash-completion/completions/gum
gum completion fish > ~/.config/fish/completions/gum.fish
gum completion zsh > _gum    # move it to a folder in $fpath
gum man > gum.1
```

Next: [Prompts](prompts.md) and [Output](output.md).
