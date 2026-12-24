# Getting started

## Install

Download the `.run` file of the [latest release](https://github.com/asekii-org/conchula/releases/latest) and run it:

```sh
sh ./conchula-VERSION.run --prefix ~/.local
```

Or build it from a checkout, which needs Crystal 1.23 or later (the [README](https://github.com/asekii-org/conchula#build)
lists the rest):

```sh
make install PREFIX=~/.local
```

Either way two programs are installed, `conchula` and `conchula-service`. Keep them in the same folder: `conchula` runs the other.
`gum` is installed as an alias of `conchula`, so scripts written for gum run unchanged. Check that `conchula` is on your `PATH`:

```sh
conchula --version
```

## A first script

```bash
#!/usr/bin/env bash
set -euo pipefail

name=$(conchula input --header "Project name" --placeholder "my-app")
kind=$(conchula choose --header "Kind" library program)

conchula confirm "Create $kind $name?" || exit 0

conchula spin --title "Creating $name" -- mkdir -p "$name"
conchula style --border rounded --padding "0 2" "Created $kind $name"
```

Each prompt draws on stderr and prints only its answer to stdout, so `$(…)` captures the answer alone.
`set -e` ends the script when a prompt is aborted with ctrl+c. [Scripting](scripting.md) covers this in detail.

## Completions and the man page

`make install` installs both. To write them yourself:

```sh
conchula completion bash > ~/.local/share/bash-completion/completions/conchula
conchula completion fish > ~/.config/fish/completions/conchula.fish
conchula completion zsh > _conchula    # move it to a folder in $fpath
conchula man > conchula.1
```

Next: [Prompts](prompts.md) and [Output](output.md).
