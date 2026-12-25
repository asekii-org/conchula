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

    app.command("choose", "Choose an option from a list of choices") { |v| Commands::Choose.run(v) }
      .key_map
      .arg("options", :strings, "Options to choose from.", optional: true)
      .flag("limit", :int, "Maximum number of options to pick", default: "1", group: "Selection")
      .flag("no-limit", :bool, "Pick unlimited number of options (ignores limit)", group: "Selection")
      .flag("ordered", :bool, "Maintain the order of the selected options", env: true)
      .flag("height", :int, "Height of the list", default: "10", env: true)
      .flag("cursor", :string, "Prefix to show on item that corresponds to the cursor position", default: "> ", env: true)
      .flag("show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: true)
      .flag("timeout", :duration, "Timeout until choose returns selected element", default: "0s", env: true)
      .flag("mouse", :bool, "Pick options with a click and scroll with the wheel", default: "false", env: true)
      .flag("header", :string, "Header value", default: "Choose:", env: true)
      .flag("cursor-prefix", :string, "Prefix to show on the cursor item (hidden if limit is 1)", default: "• ", env: true)
      .flag("selected-prefix", :string, "Prefix to show on selected items (hidden if limit is 1)", default: "✓ ", env: true)
      .flag("unselected-prefix", :string, "Prefix to show on unselected items (hidden if limit is 1)", default: "• ", env: true)
      .flag("selected", :strings, "Options that should start as selected (selects all if given *)", default: "", env: true)
      .flag("select-if-one", :bool, "Select the given option if there is only one", group: "Selection")
      .flag("input-delimiter", :string, "Option delimiter when reading from STDIN", default: "\n", env: true)
      .flag("output-delimiter", :string, "Option delimiter when writing to STDOUT", default: "\n", env: true)
      .flag("label-delimiter", :string, "Allows to set a delimiter, so options can be set as label:value", default: "", env: true)
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true)
      .padding
      .flag("quiet-empty", :bool, "Do not print diagnostics if no options are selected", default: "false", negatable: true, env: true)
      .styles("cursor.", {"foreground" => "212"})
      .styles("header.", {"foreground" => "99"})
      .styles("item.")
      .styles("selected.", {"foreground" => "212"})

    app.command("confirm", "Ask a user to confirm an action") { |v| Commands::Confirm.run(v) }
      .key_map
      .flag("default", :bool, "Default confirmation action", default: "true")
      .flag("show-output", :bool, "Print prompt and chosen action to output", default: "false")
      .flag("affirmative", :string, "The title of the affirmative action", default: "Yes")
      .flag("negative", :string, "The title of the negative action", default: "No")
      .arg("prompt", :string, "Prompt to display.", default: "Are you sure?")
      .styles("prompt.", {"margin" => "0 0 0 1", "foreground" => "#7571F9", "bold" => "true"})
      .styles("selected.", {"background" => "212", "foreground" => "230", "padding" => "0 3", "margin" => "0 1"})
      .styles("unselected.", {"background" => "235", "foreground" => "254", "padding" => "0 3", "margin" => "0 1"})
      .flag("show-help", :bool, "Show help key binds", default: "true", negatable: true, env: true)
      .flag("timeout", :duration, "Timeout until confirm returns selected value or default if provided", default: "0s", env: true)
      .flag("mouse", :bool, "Answer with a click on a button", default: "false", env: true)
      .padding

    app.command("edit", "Edit a file") { |v| Commands::Edit.run(v) }
      .key_map
      .arg("file", :string, "File to edit, created on save when missing")
      .flag("show-line-numbers", :bool, "Show line numbers", default: "true", negatable: true, env: true)
      .flag("soft-wrap", :bool, "Soft wrap lines", default: "true", negatable: true, env: true)
      .flag("show-help", :bool, "Show help key binds", default: "true", negatable: true, env: true)

    app.command("file", "Pick a file from a folder") { |v| Commands::FilePicker.run(v) }
      .key_map
      .arg("path", :string, "The path to the folder to begin traversing", optional: true, env: true)
      .flag("cursor", :string, "The cursor character", short: 'c', default: ">", env: true)
      .flag("all", :bool, "Show hidden and 'dot' files", short: 'a', default: "false", env: true)
      .flag("permissions", :bool, "Show file permissions", short: 'p', default: "true", negatable: true, env: "CONCHULA_FILE_PERMISSION")
      .flag("size", :bool, "Show file size", short: 's', default: "true", negatable: true, env: true)
      .flag("file", :bool, "Allow files selection", default: "true", env: true)
      .flag("directory", :bool, "Allow directories selection", default: "false", env: true)
      .flag("show-help", :bool, "Show help key binds", default: "true", negatable: true, env: true)
      .flag("timeout", :duration, "Timeout until command aborts without a selection", default: "0s", env: true)
      .flag("mouse", :bool, "Open and pick entries with a click and scroll with the wheel", default: "false", env: true)
      .flag("header", :string, "Header value", default: "", env: true)
      .flag("height", :int, "Maximum number of files to display", default: "10", env: true)
      .styles("cursor.", {"foreground" => "212"})
      .styles("symlink.", {"foreground" => "36"})
      .styles("directory.", {"foreground" => "99"})
      .styles("file.")
      .styles("permissions.", {"foreground" => "244"})
      .styles("selected.", {"bold" => "true", "foreground" => "212"})
      .styles("file-size.", {"width" => "8", "align" => "right", "foreground" => "240"})
      .styles("header.", {"foreground" => "99"})
      .padding

    app.command("filter", "Filter items from a list") { |v| Commands::Filter.run(v) }
      .key_map
      .arg("options", :strings, "Options to filter.", optional: true)
      .flag("indicator", :string, "Character for selection", default: "•", env: true)
      .styles("indicator.", {"foreground" => "212"})
      .flag("limit", :int, "Maximum number of options to pick", default: "1", group: "Selection")
      .flag("no-limit", :bool, "Pick unlimited number of options (ignores limit)", group: "Selection")
      .flag("select-if-one", :bool, "Select the given option if there is only one", group: "Selection")
      .flag("selected", :strings, "Options that should start as selected (selects all if given *)", default: "", env: true)
      .flag("show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: true)
      .flag("strict", :bool, "Only returns if anything matched. Otherwise return Filter", default: "true", negatable: true, group: "Selection")
      .flag("selected-prefix", :string, "Character to indicate selected items (hidden if limit is 1)", default: " ◉ ", env: true)
      .styles("selected-indicator.", {"foreground" => "212"}, env: "CONCHULA_FILTER_SELECTED_PREFIX_")
      .flag("unselected-prefix", :string, "Character to indicate unselected items (hidden if limit is 1)", default: " ○ ", env: true)
      .styles("unselected-prefix.", {"foreground" => "240"})
      .styles("header.", {"foreground" => "99"})
      .flag("header", :string, "Header value", default: "", env: true)
      .styles("text.")
      .styles("cursor-text.")
      .styles("match.", {"foreground" => "212"})
      .flag("placeholder", :string, "Placeholder value", default: "Filter...", env: true)
      .flag("prompt", :string, "Prompt to display", default: "> ", env: true)
      .styles("prompt.", {"foreground" => "240"})
      .styles("placeholder.", {"foreground" => "240"})
      .flag("width", :int, "Input width", default: "0", env: true)
      .flag("height", :int, "Input height", default: "0", env: true)
      .flag("value", :string, "Initial filter value", default: "", env: true)
      .flag("reverse", :bool, "Display from the bottom of the screen", env: true)
      .flag("fuzzy", :bool, "Enable fuzzy matching; otherwise match from start of word", default: "true", negatable: true, env: true)
      .flag("fuzzy-sort", :bool, "Sort fuzzy results by their scores", default: "true", negatable: true, env: true)
      .flag("timeout", :duration, "Timeout until filter command aborts", default: "0s", env: true)
      .flag("mouse", :bool, "Pick options with a click and scroll with the wheel", default: "false", env: true)
      .flag("input-delimiter", :string, "Option delimiter when reading from STDIN", default: "\n", env: true)
      .flag("output-delimiter", :string, "Option delimiter when writing to STDOUT", default: "\n", env: true)
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true)
      .padding
      .flag("quiet-empty", :bool, "Do not print diagnostics if no options are selected", default: "false", negatable: true, env: true)
      .flag("sort", :bool, "Sort fuzzy results by their scores", default: "true", negatable: true, env: "CONCHULA_FILTER_FUZZY_SORT", hidden: true)

    app.command("format", "Format a string using a template") { |v| Commands::Format.run(v) }
      .arg("template", :strings, "Template string to format (can also be provided via stdin)", optional: true)
      .flag("theme", :string, "Glamour theme to use for markdown formatting", default: "pink", env: true)
      .flag("language", :string, "Programming language to parse code", short: 'l', default: "", env: true)
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true)
      .flag("type", :string, "Format to use (markdown,template,code,emoji)", short: 't', default: "markdown", env: true,
        choices: %w(markdown template code emoji))

    app.command("input", "Prompt for some input") { |v| Commands::Input.run(v) }
      .key_map
      .flag("placeholder", :string, "Placeholder value", default: "Type something...", env: true)
      .flag("prompt", :string, "Prompt to display", default: "> ", env: true)
      .styles("prompt.")
      .styles("placeholder.", {"foreground" => "240"})
      .styles("cursor.", {"foreground" => "212"})
      .flag("cursor.mode", :string, "Cursor mode", default: "blink", env: true, choices: %w(blink hide static))
      .flag("value", :string, "Initial value (can also be passed via stdin)", default: "")
      .flag("char-limit", :int, "Maximum value length (0 for no limit)", default: "400")
      .flag("width", :int, "Input width (0 for terminal width)", default: "0", env: true)
      .flag("password", :bool, "Mask input characters", default: "false")
      .flag("show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: true)
      .flag("header", :string, "Header value", default: "", env: true)
      .styles("header.", {"foreground" => "240"})
      .flag("timeout", :duration, "Timeout until input aborts", default: "0s", env: true)
      .flag("mouse", :bool, "Place the cursor with a click", default: "false", env: true)
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true)
      .padding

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

    app.command("table", "Render a table of data") { |v| Commands::Table.run(v) }
      .key_map
      .flag("separator", :string, "Row separator", short: 's', default: ",")
      .flag("columns", :strings, "Column names", short: 'c')
      .flag("widths", :ints, "Column widths", short: 'w')
      .flag("height", :int, "Table height", default: "0")
      .flag("print", :bool, "static print", short: 'p', default: "false")
      .flag("file", :string, "file path", short: 'f', default: "")
      .flag("border", :string, "border style", short: 'b', default: "rounded", choices: %w(rounded thick normal hidden double none inner))
      .flag("show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: true)
      .flag("hide-count", :bool, "Hide item count on help keybinds", default: "false", negatable: true, env: true)
      .flag("lazy-quotes", :bool, "If LazyQuotes is true, a quote may appear in an unquoted field and a non-doubled quote may appear in a quoted field", default: "false", env: true)
      .flag("fields-per-record", :int, "Sets the number of expected fields per record", default: "0", env: true)
      .styles("border.")
      .styles("cell.")
      .styles("header.")
      .styles("selected.", {"foreground" => "212"})
      .flag("return-column", :int, "Which column number should be returned instead of whole row as string. Default=0 returns whole Row", short: 'r', default: "0")
      .flag("timeout", :duration, "Timeout until table returns selected row", default: "0s", env: true)
      .flag("mouse", :bool, "Pick a row with a click and scroll with the wheel", default: "false", env: true)
      .padding

    app.command("write", "Prompt for long-form text") { |v| Commands::Write.run(v) }
      .key_map
      .flag("width", :int, "Text area width (0 for terminal width)", default: "0", env: true)
      .flag("height", :int, "Text area height", default: "5", env: true)
      .flag("header", :string, "Header value", default: "", env: true)
      .flag("placeholder", :string, "Placeholder value", default: "Write something...", env: true)
      .flag("prompt", :string, "Prompt to display", default: "┃ ", env: true)
      .flag("show-cursor-line", :bool, "Show cursor line", default: "false", env: true)
      .flag("show-line-numbers", :bool, "Show line numbers", default: "false", env: true)
      .flag("value", :string, "Initial value (can be passed via stdin)", default: "", env: true)
      .flag("char-limit", :int, "Maximum value length (0 for no limit)", default: "0")
      .flag("max-lines", :int, "Maximum number of lines (0 for no limit)", default: "0")
      .flag("show-help", :bool, "Show help key binds", default: "true", negatable: true, env: true)
      .flag("cursor.mode", :string, "Cursor mode", default: "blink", env: true, choices: %w(blink hide static))
      .flag("timeout", :duration, "Timeout until write returns entered text", default: "0s", env: true)
      .flag("mouse", :bool, "Place the cursor and select with the mouse and scroll with the wheel", default: "false", env: true)
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true)
      .styles("base.")
      .styles("cursor-line-number.", {"foreground" => "7"})
      .styles("cursor-line.")
      .styles("cursor.", {"foreground" => "212"})
      .styles("end-of-buffer.", {"foreground" => "0"})
      .styles("line-number.", {"foreground" => "7"})
      .styles("header.", {"foreground" => "240"})
      .styles("placeholder.", {"foreground" => "240"})
      .styles("prompt.", {"foreground" => "7"})
      .padding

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
