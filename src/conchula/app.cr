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

    Commands::Format.register(app)

    Commands::Input.register(app)

    Commands::Join.register(app)

    Commands::Pager.register(app)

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

    Commands::StatusCommand.register(app)

    Commands::StyleCommand.register(app)

    Commands::Table.register(app)

    Commands::Write.register(app)

    Commands::Log.register(app)

    app.command("version-check", "Semver check the compatibility version") { |v| Commands::VersionCheck.run(v) }
      .arg("constraint", :string, "Semantic version constraint")

    app.prepare { |v| context.key_map = TUI::KeyMap.parse(v.strings?("map") || [] of String) }
    app
  end
end
