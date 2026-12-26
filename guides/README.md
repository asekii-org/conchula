# Guides

How to use conchula from the command line, from shell scripts and from Crystal programs.
`conchula <command> --help` lists every flag.

| Guide                                         | Covers                                                                    |
|-----------------------------------------------|---------------------------------------------------------------------------|
| [Getting started](getting-started.md)         | installing, a first script, completions                                   |
| [Scripting](scripting.md)                     | output, exit statuses, timeouts, piping                                   |
| [Prompts](prompts.md)                         | `choose`, `filter`, `confirm`, `input`, `write`, `file`, `table`          |
| [Output](output.md)                           | `style`, `join`, `format`, `table --print`, `log`, `spin`                 |
| [Colors and defaults](styling.md)             | style flags and `CONCHULA_*` variables                                    |
| [Sessions](sessions.md)                       | panes for scripts, terminal panes, a small multiplexer                    |
| [Shell, pager and editor](shell-and-pager.md) | `conchula shell`, `conchula status`, `conchula pager` and `conchula edit` |
| [Crystal](crystal.md)                         | the commands as methods, for Crystal programs                             |

Scripts to run and copy from are in [`examples/`](https://github.com/asekii-org/conchula/tree/main/examples).
