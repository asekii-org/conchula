module Conchula
  # Version line `conchula --version` prints.
  VERSION_LINE = begin
    sha = {{ `git -C "#{__DIR__}" rev-parse --short=7 HEAD 2>/dev/null || true`.chomp.stringify }}
    sha.size >= 7 ? "conchula version #{VERSION} (#{sha})" : "conchula version #{VERSION}"
  end

  # Returns conchula's command-line interface: every command with its arguments and flags.
  def self.app : CLI::App
    app = CLI::App.new("conchula", "A TUI toolkit for shell scripts: prompts, styling and pane sessions as commands.", VERSION_LINE)

    # Hidden commands come first, as in gum's command struct; completion scripts depend on the order.
    completion = app.group("completion", "Request shell completion", hidden: true)
    completion.command("bash", "Generate the autocompletion script for bash") { Commands::Completion.bash(app) }
    completion.command("zsh", "Generate the autocompletion script for zsh") { Commands::Completion.zsh(app) }
    completion.command("fish", "Generate the autocompletion script for fish") { Commands::Completion.fish(app) }
    app.command("man", "Generate man pages", hidden: true) { Commands::Man.run(app) }

    app.command("args", "Parse the arguments of a script into variables") { |v| Commands::Args.run(v) }
      .arg("args", :strings, "The script's arguments, after --", optional: true)
      .flag("shell", :string, "Shell that evaluates the output", default: "bash", choices: %w[bash zsh fish])
      .flag("prefix", :string, "Start of every variable name", default: "arg_")

    Commands::Choose.register(app)

    Commands::Confirm.register(app)

    app.command("edit", "Edit a file") { |v| Commands::Edit.run(v) }
      .key_map
      .arg("file", :string, "File to edit, created on save when missing")
      .flag("show-line-numbers", :bool, "Show line numbers", default: "true", negatable: true, env: true)
      .flag("soft-wrap", :bool, "Soft wrap lines", default: "true", negatable: true, env: true)
      .flag("show-help", :bool, "Show help key binds", default: "true", negatable: true, env: true)

    Commands::FilePicker.register(app)

    Commands::Filter.register(app)

    app.command("format", "Format a string using a template") { |v| Commands::Format.run(v) }
      .arg("template", :strings, "Template string to format (can also be provided via stdin)", optional: true)
      .flag("theme", :string, "Glamour theme to use for markdown formatting", default: "pink", env: true)
      .flag("language", :string, "Programming language to parse code", short: 'l', default: "", env: true)
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true)
      .flag("type", :string, "Format to use (markdown,template,code,emoji)", short: 't', default: "markdown", env: true,
        choices: %w(markdown template code emoji))

    Commands::Input.register(app)

    app.command("join", "Join text vertically or horizontally") { |v| Commands::Join.run(v) }
      .arg("text", :strings, "Text to join.")
      .flag("align", :string, "Text alignment", default: "left", choices: %w(left center right bottom middle top))
      .flag("horizontal", :bool, "Join (potentially multi-line) strings horizontally")
      .flag("vertical", :bool, "Join (potentially multi-line) strings vertically")

    app.command("pager", "Scroll through a file") { |v| Commands::Pager.run(v) }
      .key_map
      .styles("", {"border" => "rounded", "padding" => "0 1", "border-foreground" => "212"})
      .arg("content", :string, "Display content to scroll", optional: true)
      .flag("show-line-numbers", :bool, "Show line numbers", default: "true")
      .styles("line-number.", {"foreground" => "237"})
      .flag("soft-wrap", :bool, "Soft wrap lines", default: "true", negatable: true)
      .flag("code-blocks", :string, "How code lines wider than the pager show while wrapping", default: "wrap",
        env: true, choices: %w(wrap cut scroll box))
      .styles("match.", {"foreground" => "212", "bold" => "true"})
      .styles("match-highlight.", {"foreground" => "235", "background" => "225", "bold" => "true"}, env: "CONCHULA_PAGER_MATCH_HIGH_")
      .flag("timeout", :duration, "Timeout until command exits", default: "0s", env: true)
      .styles("help.", {"foreground" => "241"})

    session = app.group("session", "Show the conchula commands of a script in panes")
    session.command("run", "Run a command with its conchula commands in panes") { |v| Commands::Session.run(v) }
      .key_map("CONCHULA_SESSION_MAP")
      .arg("command", :strings, "Command to run")
      .flag("layout", :string, "Panes, such as row(log, box(menu, title=Menu):40%)", default: "log", env: true)
      .flag("scrollback", :int, "Log lines to keep", default: "10000", env: true)
      .styles("border.", {"foreground" => "240"})
    session.command("start", "Start a session and print the lines that point conchula at it") { |v| Commands::Session.start(v) }
      .key_map("CONCHULA_SESSION_MAP")
      .flag("layout", :string, "Panes, such as row(log, box(menu, title=Menu):40%)", default: "log", env: true)
      .flag("scrollback", :int, "Log lines to keep", default: "10000", env: true)
      .flag("owner", :int, "Process whose end ends the session (default the parent)", default: "0")
      .styles("border.", {"foreground" => "240"})
    session.command("stop", "End the session CONCHULA_SESSION names") { |v| Commands::Session.stop(v) }
    session.command("emit", "Send an event to the scripts listening in the session") { |v| Commands::Session.emit(v) }
      .arg("name", :string, "Name of the event, one word")
      .arg("data", :string, "What to send with it, one line", optional: true)
    session.command("events", "Print the events of the session, one per line") { |v| Commands::Session.events(v) }
      .arg("names", :strings, "Events to print (default all)", optional: true)
      .flag("count", :int, "End after this many events (0 for no end)", default: "0", env: true)
      .flag("timeout", :duration, "Timeout until the events have come", default: "0s", env: true)
    session.command("serve", "Serve a session on the terminal", hidden: true) { |v| Commands::Session.serve(v) }
      .key_map("CONCHULA_SESSION_MAP")
      .flag("socket", :string, "Socket to listen on", default: "")
      .flag("layout", :string, "Panes", default: "log")
      .flag("owner", :int, "Process whose end ends the session", default: "0")
      .flag("scrollback", :int, "Log lines to keep", default: "10000")
      .styles("border.", {"foreground" => "240"})

    app.command("shell", "Run commands from a prompt line with their output in a pager") { |v| Commands::Shell.run(v) }
      .key_map
      .flag("shell", :string, "Shell that runs each command (default $SHELL)", default: "", env: true)
      .flag("prompt", :string, "Prompt to display", default: "> ", env: true)
      .styles("prompt.", {"foreground" => "212"})
      .flag("placeholder", :string, "Placeholder value", default: "Type a command, ! for a terminal, / for conchula's", env: true)
      .flag("history", :string, "History file (- for none)", default: "", env: true)
      .flag("scrollback", :int, "Output lines to keep", default: "10000", env: true)
      .flag("max-lines", :int, "Lines the prompt grows to", default: "10", env: true)
      .flag("block-height", :int, "Height of a command's output box (0 for none)", default: "15", env: true)
      .flag("fold", :string, "How command output starts: auto boxes it but shows failures whole, all boxes every block, none boxes nothing", default: "auto",
        env: true, choices: %w(auto all none))
      .flag("border", :string, "Box around the shell", default: "rounded", env: true,
        choices: %w(rounded thick normal double hidden none))
      .styles("border.", {"foreground" => "240"})
      .styles("command.", {"foreground" => "212", "bold" => "true"})
      .styles("status.", {"foreground" => "241"})
      .styles("match.", {"foreground" => "212", "bold" => "true"})
      .styles("match-highlight.", {"foreground" => "235", "background" => "225", "bold" => "true"}, env: "CONCHULA_SHELL_MATCH_HIGH_")

    app.command("term", "Run a program on a terminal in conchula's screen or a session pane") { |v| Commands::TermCommand.run(v) }
      .key_map
      .arg("command", :strings, "Program to run (default $SHELL)", optional: true)
      .flag("scrollback", :int, "Lines of history to keep", default: "10000", env: true)
      .flag("timeout", :duration, "Timeout until the program is ended", default: "0s", env: true)

    app.command("spin", "Display spinner while running a command") { |v| Commands::Spin.run(v) }
      .key_map
      .arg("command", :strings, "Command to run")
      .flag("show-output", :bool, "Show or pipe output of command during execution (shows both STDOUT and STDERR)", default: "false", env: true)
      .flag("show-error", :bool, "Show output of command only if the command fails", default: "false", env: true)
      .flag("show-stdout", :bool, "Show STDOUT output", default: "false", env: true)
      .flag("show-stderr", :bool, "Show STDERR errput", default: "false", env: true)
      .flag("spinner", :string, "Spinner type", short: 's', default: "dot", env: true, type_name: "spinner",
        choices: %w(line dot minidot jump pulse points globe moon monkey meter hamburger))
      .styles("spinner.", {"foreground" => "212"})
      .flag("title", :string, "Text to display to user while spinning", default: "Loading...", env: true)
      .styles("title.")
      .flag("align", :string, "Alignment of spinner with regard to the title", short: 'a', default: "left", env: true, type_name: "align",
        choices: %w(left right))
      .flag("timeout", :duration, "Timeout until spin command aborts", default: "0s", env: true)
      .padding

    app.command("status", "Print the directory, branch, exit code and duration for a prompt") { |v| Commands::StatusCommand.run(v) }
      .flag("directory", :string, "Directory to show instead of the current one", default: "")
      .flag("exit-code", :int, "Exit code of the last command, shown unless it is 0", default: "0")
      .flag("duration", :duration, "How long the last command took", default: "0s")
      .flag("min-duration", :duration, "Shortest duration to show", default: "1s", env: true)
      .flag("width", :int, "Width to fill, 0 for as short as possible", default: "0", env: true)
      .flag("shell", :string, "Shell whose prompt shows the line", default: "none", env: true,
        choices: %w(none zsh bash fish))
      .styles("directory.", {"foreground" => "6"})
      .styles("branch.", {"foreground" => "5"})
      .styles("exit-code.", {"foreground" => "1"})
      .styles("duration.", {"foreground" => "241"})

    app.command("style", "Apply coloring, borders, spacing to text") { |v| Commands::StyleCommand.run(v) }
      .arg("text", :strings, "Text to which to apply the style", optional: true)
      .flag("trim", :bool, "Trim whitespaces on every input line", default: "false")
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true)
      .styles(env: "", visible: true)

    Commands::Table.register(app)

    Commands::Write.register(app)

    app.command("log", "Log messages to output") { |v| Commands::Log.run(v) }
      .arg("text", :strings, "Text to log")
      .flag("file", :string, "Log to file", short: 'o')
      .flag("format", :bool, "Format message using printf", short: 'f')
      .flag("formatter", :string, "The log formatter to use", default: "text", choices: %w(json logfmt text))
      .flag("level", :string, "The log level to use", short: 'l', default: "none", choices: %w(none debug info warn error fatal))
      .flag("prefix", :string, "Prefix to print before the message")
      .flag("structured", :bool, "Use structured logging", short: 's')
      .flag("time", :string, "The time format to use (kitchen, layout, ansic, rfc822, etc...)", short: 't', default: "")
      .flag("min-level", :string, "Minimal level to show", default: "", env: "CONCHULA_LOG_LEVEL")
      .styles("level.", {"bold" => "true"})
      .styles("time.")
      .styles("prefix.", {"bold" => "true", "faint" => "true"})
      .styles("message.")
      .styles("key.", {"faint" => "true"})
      .styles("value.")
      .styles("separator.", {"faint" => "true"})
      .xor("format", "structured")

    app.command("version-check", "Semver check the compatibility version") { |v| Commands::VersionCheck.run(v) }
      .arg("constraint", :string, "Semantic version constraint")

    app.prepare { |v| context.key_map = TUI::KeyMap.parse(v.strings?("map") || [] of String) }
    app
  end
end
