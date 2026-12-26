# Crystal

Call conchula from a Crystal program: the prompts, output commands and sessions are methods of `Conchula`.

## Add the shard

In `shard.yml`:

```yaml
dependencies:
  conchula:
    github: asekii-org/conchula
```

Run `shards install`, then:

```crystal
require "conchula"

name = Conchula.input(header: "Project name")
if name && Conchula.confirm("Create #{name}?")
  puts Conchula.style("Created #{name}", border: :rounded, padding: {0, 1})
end
```

The program does not need the `conchula` binary, except for shell scripts that call it in a session.

## Options

Options have the names and defaults of the command's flags, with `_` for `-`: `--char-limit 20` is `char_limit: 20`.
`conchula <command> --help` explains each. Timeouts are a `Time::Span`, such as `timeout: 10.seconds`.

Three things differ from the commands:

- Methods do not read `CONCHULA_*` variables or standard input. Pass what they need as arguments.
- Methods return their result instead of printing it. Only `log`, `pager`, the screen of a prompt and
  the log of a session write anything.
- Flags about reading, printing or splitting text, such as `--output-delimiter` or `--show-output`, have no option.

## Prompts

| Method                                                   | Returns                                        |
|----------------------------------------------------------|------------------------------------------------|
| `choose(options)`, `filter(options)`                     | the chosen `String`, or `nil`                  |
| `choose(options, limit: 3)`, `filter(options, limit: 3)` | the chosen `Array(String)`, empty for none     |
| `confirm(prompt)`                                        | `true` or `false`                              |
| `input`, `write`                                         | the text, or `nil`                             |
| `file(path)`                                             | the absolute path of the chosen file, or `nil` |
| `table(rows)`                                            | the chosen row as `Array(String)`, or `nil`    |

`nil` means the user left with esc; `confirm` returns `false` then. In `filter` the first esc leaves the search box and
the second one the prompt. `limit: nil` lets the user choose any number.

```crystal
require "conchula"

toppings = Conchula.choose(%w[cheese olives basil], limit: nil, header: "Toppings")
puts toppings.join(", ")
```

The first row given to `table` holds the column names, unless `columns` names them:

```crystal
require "conchula"

servers = [["web", "10.0.0.1"], ["db", "10.0.0.2"]]
if row = Conchula.table(servers, columns: %w[Name Address])
  puts "Connecting to #{row[1]}"
end
```

## Output

| Method                 | Does                                                                  |
|------------------------|-----------------------------------------------------------------------|
| `style(text)`          | returns the text with colors, borders and spacing                     |
| `join(texts)`          | returns blocks of text side by side, or stacked with `vertical: true` |
| `format(text)`         | returns Markdown, code, a template or emoji rendered for the terminal |
| `status`               | returns a prompt line, as `conchula status` prints it                 |
| `log(message, fields)` | writes a log line to standard error, or to `file`                     |
| `pager(text)`          | shows text to scroll through; it takes the text, not a path           |

```crystal
require "conchula"

left = Conchula.style("Build", border: :rounded, padding: {0, 2})
right = Conchula.style("Passed", border: :rounded, padding: {0, 2}, foreground: "2")
puts Conchula.join([left, right])
puts Conchula.format("Took {--bold 3s}", type: :template)
Conchula.log("deployed", {env: "prod", version: 12}, level: "info")
```

`log` with `level: "fatal"` writes the line but does not end the program.

## Styles

Style flags with a prefix become one option: `--cursor.foreground 212` is `cursor_style: {foreground: "212"}`. The
fields you name change; the others keep their defaults.

```crystal
require "conchula"

Conchula.choose(%w[eu us], cursor_style: {foreground: "212", bold: true})
```

`Conchula.style` takes the same fields directly:

| Field                                                                | Value                                                                            |
|----------------------------------------------------------------------|----------------------------------------------------------------------------------|
| `foreground`, `background`, `border_foreground`, `border_background` | a color, such as `"212"` or `"#ff8800"`                                          |
| `border`                                                             | a border name, such as `:rounded`                                                |
| `align`                                                              | a position, such as `:center`                                                    |
| `width`, `height`                                                    | a number of cells                                                                |
| `margin`, `padding`                                                  | a number for all sides, `{vertical, horizontal}` or `{top, right, bottom, left}` |
| `bold`, `faint`, `italic`, `strikethrough`, `underline`              | `true` or `false`                                                                |

[Colors and defaults](styling.md) shows the same fields as flags.

## Spinner

`spin` shows a spinner while its block runs and returns the block's value:

```crystal
require "conchula"

lines = Conchula.spin(title: "Counting") do
  sleep 1.second
  42
end
puts lines
```

The spinner moves only while the block waits, for example for a network, a process or `sleep`. A long calculation
stops the animation, and ctrl+c and the timeout wait for it too.

## Programs

`term` runs a program on a terminal inside the screen and returns its exit status. Without a command it runs your shell.

```crystal
require "conchula"

status = Conchula.term(["sh", "-c", "echo hello; sleep 1; exit 3"])
puts "Ended with #{status}"
```

## Sessions

`session` runs a block with its prompts in panes and returns the block's value. `layout` takes the text that
[Layouts](sessions.md#layouts) describes.

```crystal
require "conchula"

Conchula.session(layout: "row(log, column(box(size, title=Size), box(color, title=Color)):40%)") do |s|
  s.puts "Pick both"
  size = s.spawn("size") { Conchula.choose(%w[S M L]) }
  color = s.spawn("color") { Conchula.choose(%w[red blue]) }
  s.puts "Ordered #{size.value} in #{color.value}"
end
```

| Method                                  | Does                                                                                                   |
|-----------------------------------------|--------------------------------------------------------------------------------------------------------|
| `s.pane(name) { … }`                    | runs the block with its prompts in that pane and returns its value                                     |
| `s.spawn(name) { … }`                   | does so in the background; `value` of the task it returns waits for the result                         |
| `s.puts`, `s.print`                     | write to the `log` pane                                                                                |
| `s.run(command, args)`                  | runs a program with its output in the log and returns its exit status, 127 if there is no such program |
| `s.emit(name, data)`                    | sends an event                                                                                         |
| `s.events(*names) { \|name, data\| … }` | yields events as they come, all of them without names; `count` and `timeout` end it                    |

- Print with `s.puts`. Plain `puts` draws over the panes.
- The log is printed to standard output when the session ends.
- The session ends with its block. Call `value` on every task whose answer you need: a prompt still open at the end is
  aborted.
- `conchula` commands of a script started with `s.run` draw in the panes, and its
  [events](sessions.md#events) reach `s.events`. These need the `conchula` binary.
- A session cannot start inside another one.

```crystal
require "conchula"

status = Conchula.session do |s|
  s.puts "Building"
  s.run("sh", ["-c", "echo compiled; exit 2"])
end
puts "Build failed" unless status == 0
```

## Errors

| Exception            | Raised when                                                                               |
|----------------------|-------------------------------------------------------------------------------------------|
| `Conchula::Aborted`  | the user presses ctrl+c                                                                   |
| `Conchula::TimedOut` | `timeout` passes; `confirm` returns the answer in focus instead                           |
| `Conchula::Error`    | the arguments cannot work, such as no options to choose from, or a prompt has no terminal |

```crystal
require "conchula"

begin
  Conchula.input(header: "Name", timeout: 30.seconds)
rescue Conchula::Aborted
  exit 130
rescue Conchula::TimedOut
  puts "No answer"
end
```

An exception in the block of `spin`, `session`, `pane` or `spawn` reaches you with the terminal restored; for `spawn`,
when you call `value`. After ctrl+c or a timeout, a block that is still running goes on in the background until it
finishes or the program ends.
