module Conchula
  # Version line `conchula --version` prints.
  VERSION_LINE = begin
    sha = {{ `git -C "#{__DIR__}" rev-parse --short=7 HEAD 2>/dev/null || true`.chomp.stringify }}
    sha.size >= 7 ? "conchula version #{VERSION} (#{sha})" : "conchula version #{VERSION}"
  end

  # Returns conchula's command-line interface: every command with its arguments and flags.
  def self.app : CLI::App
    app = CLI::App.new("conchula", "A tool for #{Style.new.foreground("212").render("glamorous")} shell scripts.", VERSION_LINE)

    # Hidden commands come first, as in gum's command struct; completion scripts depend on the order.
    completion = app.group("completion", "Request shell completion", hidden: true)
    completion.command("bash", "Generate the autocompletion script for bash") { Commands::Completion.bash(app) }
    completion.command("zsh", "Generate the autocompletion script for zsh") { Commands::Completion.zsh(app) }
    completion.command("fish", "Generate the autocompletion script for fish") { Commands::Completion.fish(app) }
    app.command("man", "Generate man pages", hidden: true) { Commands::Man.run(app) }

    app.command("choose", "Choose an option from a list of choices") { |v| Commands::Choose.run(v) }
      .arg("options", :strings, "Options to choose from.", optional: true)
      .flag("limit", :int, "Maximum number of options to pick", default: "1", group: "Selection")
      .flag("no-limit", :bool, "Pick unlimited number of options (ignores limit)", group: "Selection")
      .flag("ordered", :bool, "Maintain the order of the selected options", env: "CONCHULA_CHOOSE_ORDERED")
      .flag("height", :int, "Height of the list", default: "10", env: "CONCHULA_CHOOSE_HEIGHT")
      .flag("cursor", :string, "Prefix to show on item that corresponds to the cursor position", default: "> ", env: "CONCHULA_CHOOSE_CURSOR")
      .flag("show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: "CONCHULA_CHOOSE_SHOW_HELP")
      .flag("timeout", :duration, "Timeout until choose returns selected element", default: "0s", env: "CONCHULA_CHOOSE_TIMEOUT")
      .flag("mouse", :bool, "Pick options with a click and scroll with the wheel", default: "false", env: "CONCHULA_CHOOSE_MOUSE")
      .flag("header", :string, "Header value", default: "Choose:", env: "CONCHULA_CHOOSE_HEADER")
      .flag("cursor-prefix", :string, "Prefix to show on the cursor item (hidden if limit is 1)", default: "• ", env: "CONCHULA_CHOOSE_CURSOR_PREFIX")
      .flag("selected-prefix", :string, "Prefix to show on selected items (hidden if limit is 1)", default: "✓ ", env: "CONCHULA_CHOOSE_SELECTED_PREFIX")
      .flag("unselected-prefix", :string, "Prefix to show on unselected items (hidden if limit is 1)", default: "• ", env: "CONCHULA_CHOOSE_UNSELECTED_PREFIX")
      .flag("selected", :strings, "Options that should start as selected (selects all if given *)", default: "", env: "CONCHULA_CHOOSE_SELECTED")
      .flag("select-if-one", :bool, "Select the given option if there is only one", group: "Selection")
      .flag("input-delimiter", :string, "Option delimiter when reading from STDIN", default: "\n", env: "CONCHULA_CHOOSE_INPUT_DELIMITER")
      .flag("output-delimiter", :string, "Option delimiter when writing to STDOUT", default: "\n", env: "CONCHULA_CHOOSE_OUTPUT_DELIMITER")
      .flag("label-delimiter", :string, "Allows to set a delimiter, so options can be set as label:value", default: "", env: "CONCHULA_CHOOSE_LABEL_DELIMITER")
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: "CONCHULA_CHOOSE_STRIP_ANSI")
      .flag("padding", :string, "Padding", default: "0 0", group: "Style Flags", env: "CONCHULA_CHOOSE_PADDING")
      .flag("quiet-empty", :bool, "Do not print diagnostics if no options are selected", default: "false", negatable: true, env: "CONCHULA_CHOOSE_QUIET_EMPTY")
      .styles("cursor.", "CONCHULA_CHOOSE_CURSOR_", {"foreground" => "212"})
      .styles("header.", "CONCHULA_CHOOSE_HEADER_", {"foreground" => "99"})
      .styles("item.", "CONCHULA_CHOOSE_ITEM_")
      .styles("selected.", "CONCHULA_CHOOSE_SELECTED_", {"foreground" => "212"})

    app.command("confirm", "Ask a user to confirm an action") { |v| Commands::Confirm.run(v) }
      .flag("default", :bool, "Default confirmation action", default: "true")
      .flag("show-output", :bool, "Print prompt and chosen action to output", default: "false")
      .flag("affirmative", :string, "The title of the affirmative action", default: "Yes")
      .flag("negative", :string, "The title of the negative action", default: "No")
      .arg("prompt", :string, "Prompt to display.", default: "Are you sure?")
      .styles("prompt.", "CONCHULA_CONFIRM_PROMPT_", {"margin" => "0 0 0 1", "foreground" => "#7571F9", "bold" => "true"})
      .styles("selected.", "CONCHULA_CONFIRM_SELECTED_", {"background" => "212", "foreground" => "230", "padding" => "0 3", "margin" => "0 1"})
      .styles("unselected.", "CONCHULA_CONFIRM_UNSELECTED_", {"background" => "235", "foreground" => "254", "padding" => "0 3", "margin" => "0 1"})
      .flag("show-help", :bool, "Show help key binds", default: "true", negatable: true, env: "CONCHULA_CONFIRM_SHOW_HELP")
      .flag("timeout", :duration, "Timeout until confirm returns selected value or default if provided", default: "0s", env: "CONCHULA_CONFIRM_TIMEOUT")
      .flag("mouse", :bool, "Answer with a click on a button", default: "false", env: "CONCHULA_CONFIRM_MOUSE")
      .flag("padding", :string, "Padding", default: "0 0", group: "Style Flags", env: "CONCHULA_CONFIRM_PADDING")

    app.command("edit", "Edit a file") { |v| Commands::Edit.run(v) }
      .arg("file", :string, "File to edit, created on save when missing")
      .flag("show-line-numbers", :bool, "Show line numbers", default: "true", negatable: true, env: "CONCHULA_EDIT_SHOW_LINE_NUMBERS")
      .flag("soft-wrap", :bool, "Soft wrap lines", default: "true", negatable: true, env: "CONCHULA_EDIT_SOFT_WRAP")
      .flag("show-help", :bool, "Show help key binds", default: "true", negatable: true, env: "CONCHULA_EDIT_SHOW_HELP")

    app.command("file", "Pick a file from a folder") { |v| Commands::FilePicker.run(v) }
      .arg("path", :string, "The path to the folder to begin traversing", optional: true, env: "CONCHULA_FILE_PATH")
      .flag("cursor", :string, "The cursor character", short: 'c', default: ">", env: "CONCHULA_FILE_CURSOR")
      .flag("all", :bool, "Show hidden and 'dot' files", short: 'a', default: "false", env: "CONCHULA_FILE_ALL")
      .flag("permissions", :bool, "Show file permissions", short: 'p', default: "true", negatable: true, env: "CONCHULA_FILE_PERMISSION")
      .flag("size", :bool, "Show file size", short: 's', default: "true", negatable: true, env: "CONCHULA_FILE_SIZE")
      .flag("file", :bool, "Allow files selection", default: "true", env: "CONCHULA_FILE_FILE")
      .flag("directory", :bool, "Allow directories selection", default: "false", env: "CONCHULA_FILE_DIRECTORY")
      .flag("show-help", :bool, "Show help key binds", default: "true", negatable: true, env: "CONCHULA_FILE_SHOW_HELP")
      .flag("timeout", :duration, "Timeout until command aborts without a selection", default: "0s", env: "CONCHULA_FILE_TIMEOUT")
      .flag("mouse", :bool, "Open and pick entries with a click and scroll with the wheel", default: "false", env: "CONCHULA_FILE_MOUSE")
      .flag("header", :string, "Header value", default: "", env: "CONCHULA_FILE_HEADER")
      .flag("height", :int, "Maximum number of files to display", default: "10", env: "CONCHULA_FILE_HEIGHT")
      .styles("cursor.", "CONCHULA_FILE_CURSOR_", {"foreground" => "212"})
      .styles("symlink.", "CONCHULA_FILE_SYMLINK_", {"foreground" => "36"})
      .styles("directory.", "CONCHULA_FILE_DIRECTORY_", {"foreground" => "99"})
      .styles("file.", "CONCHULA_FILE_FILE_")
      .styles("permissions.", "CONCHULA_FILE_PERMISSIONS_", {"foreground" => "244"})
      .styles("selected.", "CONCHULA_FILE_SELECTED_", {"bold" => "true", "foreground" => "212"})
      .styles("file-size.", "CONCHULA_FILE_FILE_SIZE_", {"width" => "8", "align" => "right", "foreground" => "240"})
      .styles("header.", "CONCHULA_FILE_HEADER_", {"foreground" => "99"})
      .flag("padding", :string, "Padding", default: "0 0", group: "Style Flags", env: "CONCHULA_FILE_PADDING")

    app.command("filter", "Filter items from a list") { |v| Commands::Filter.run(v) }
      .arg("options", :strings, "Options to filter.", optional: true)
      .flag("indicator", :string, "Character for selection", default: "•", env: "CONCHULA_FILTER_INDICATOR")
      .styles("indicator.", "CONCHULA_FILTER_INDICATOR_", {"foreground" => "212"})
      .flag("limit", :int, "Maximum number of options to pick", default: "1", group: "Selection")
      .flag("no-limit", :bool, "Pick unlimited number of options (ignores limit)", group: "Selection")
      .flag("select-if-one", :bool, "Select the given option if there is only one", group: "Selection")
      .flag("selected", :strings, "Options that should start as selected (selects all if given *)", default: "", env: "CONCHULA_FILTER_SELECTED")
      .flag("show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: "CONCHULA_FILTER_SHOW_HELP")
      .flag("strict", :bool, "Only returns if anything matched. Otherwise return Filter", default: "true", negatable: true, group: "Selection")
      .flag("selected-prefix", :string, "Character to indicate selected items (hidden if limit is 1)", default: " ◉ ", env: "CONCHULA_FILTER_SELECTED_PREFIX")
      .styles("selected-indicator.", "CONCHULA_FILTER_SELECTED_PREFIX_", {"foreground" => "212"})
      .flag("unselected-prefix", :string, "Character to indicate unselected items (hidden if limit is 1)", default: " ○ ", env: "CONCHULA_FILTER_UNSELECTED_PREFIX")
      .styles("unselected-prefix.", "CONCHULA_FILTER_UNSELECTED_PREFIX_", {"foreground" => "240"})
      .styles("header.", "CONCHULA_FILTER_HEADER_", {"foreground" => "99"})
      .flag("header", :string, "Header value", default: "", env: "CONCHULA_FILTER_HEADER")
      .styles("text.", "CONCHULA_FILTER_TEXT_")
      .styles("cursor-text.", "CONCHULA_FILTER_CURSOR_TEXT_")
      .styles("match.", "CONCHULA_FILTER_MATCH_", {"foreground" => "212"})
      .flag("placeholder", :string, "Placeholder value", default: "Filter...", env: "CONCHULA_FILTER_PLACEHOLDER")
      .flag("prompt", :string, "Prompt to display", default: "> ", env: "CONCHULA_FILTER_PROMPT")
      .styles("prompt.", "CONCHULA_FILTER_PROMPT_", {"foreground" => "240"})
      .styles("placeholder.", "CONCHULA_FILTER_PLACEHOLDER_", {"foreground" => "240"})
      .flag("width", :int, "Input width", default: "0", env: "CONCHULA_FILTER_WIDTH")
      .flag("height", :int, "Input height", default: "0", env: "CONCHULA_FILTER_HEIGHT")
      .flag("value", :string, "Initial filter value", default: "", env: "CONCHULA_FILTER_VALUE")
      .flag("reverse", :bool, "Display from the bottom of the screen", env: "CONCHULA_FILTER_REVERSE")
      .flag("fuzzy", :bool, "Enable fuzzy matching; otherwise match from start of word", default: "true", negatable: true, env: "CONCHULA_FILTER_FUZZY")
      .flag("fuzzy-sort", :bool, "Sort fuzzy results by their scores", default: "true", negatable: true, env: "CONCHULA_FILTER_FUZZY_SORT")
      .flag("timeout", :duration, "Timeout until filter command aborts", default: "0s", env: "CONCHULA_FILTER_TIMEOUT")
      .flag("mouse", :bool, "Pick options with a click and scroll with the wheel", default: "false", env: "CONCHULA_FILTER_MOUSE")
      .flag("input-delimiter", :string, "Option delimiter when reading from STDIN", default: "\n", env: "CONCHULA_FILTER_INPUT_DELIMITER")
      .flag("output-delimiter", :string, "Option delimiter when writing to STDOUT", default: "\n", env: "CONCHULA_FILTER_OUTPUT_DELIMITER")
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: "CONCHULA_FILTER_STRIP_ANSI")
      .flag("padding", :string, "Padding", default: "0 0", group: "Style Flags", env: "CONCHULA_FILTER_PADDING")
      .flag("quiet-empty", :bool, "Do not print diagnostics if no options are selected", default: "false", negatable: true, env: "CONCHULA_FILTER_QUIET_EMPTY")
      .flag("sort", :bool, "Sort fuzzy results by their scores", default: "true", negatable: true, env: "CONCHULA_FILTER_FUZZY_SORT", hidden: true)

    app.command("format", "Format a string using a template") { |v| Commands::Format.run(v) }
      .arg("template", :strings, "Template string to format (can also be provided via stdin)", optional: true)
      .flag("theme", :string, "Glamour theme to use for markdown formatting", default: "pink", env: "CONCHULA_FORMAT_THEME")
      .flag("language", :string, "Programming language to parse code", short: 'l', default: "", env: "CONCHULA_FORMAT_LANGUAGE")
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: "CONCHULA_FORMAT_STRIP_ANSI")
      .flag("type", :string, "Format to use (markdown,template,code,emoji)", short: 't', default: "markdown", env: "CONCHULA_FORMAT_TYPE",
        choices: %w(markdown template code emoji))

    app.command("input", "Prompt for some input") { |v| Commands::Input.run(v) }
      .flag("placeholder", :string, "Placeholder value", default: "Type something...", env: "CONCHULA_INPUT_PLACEHOLDER")
      .flag("prompt", :string, "Prompt to display", default: "> ", env: "CONCHULA_INPUT_PROMPT")
      .styles("prompt.", "CONCHULA_INPUT_PROMPT_")
      .styles("placeholder.", "CONCHULA_INPUT_PLACEHOLDER_", {"foreground" => "240"})
      .styles("cursor.", "CONCHULA_INPUT_CURSOR_", {"foreground" => "212"})
      .flag("cursor.mode", :string, "Cursor mode", default: "blink", env: "CONCHULA_INPUT_CURSOR_MODE", choices: %w(blink hide static))
      .flag("value", :string, "Initial value (can also be passed via stdin)", default: "")
      .flag("char-limit", :int, "Maximum value length (0 for no limit)", default: "400")
      .flag("width", :int, "Input width (0 for terminal width)", default: "0", env: "CONCHULA_INPUT_WIDTH")
      .flag("password", :bool, "Mask input characters", default: "false")
      .flag("show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: "CONCHULA_INPUT_SHOW_HELP")
      .flag("header", :string, "Header value", default: "", env: "CONCHULA_INPUT_HEADER")
      .styles("header.", "CONCHULA_INPUT_HEADER_", {"foreground" => "240"})
      .flag("timeout", :duration, "Timeout until input aborts", default: "0s", env: "CONCHULA_INPUT_TIMEOUT")
      .flag("mouse", :bool, "Place the cursor with a click", default: "false", env: "CONCHULA_INPUT_MOUSE")
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: "CONCHULA_INPUT_STRIP_ANSI")
      .flag("padding", :string, "Padding", default: "0 0", group: "Style Flags", env: "CONCHULA_INPUT_PADDING")

    app.command("join", "Join text vertically or horizontally") { |v| Commands::Join.run(v) }
      .arg("text", :strings, "Text to join.")
      .flag("align", :string, "Text alignment", default: "left", choices: %w(left center right bottom middle top))
      .flag("horizontal", :bool, "Join (potentially multi-line) strings horizontally")
      .flag("vertical", :bool, "Join (potentially multi-line) strings vertically")

    app.command("pager", "Scroll through a file") { |v| Commands::Pager.run(v) }
      .styles("", "CONCHULA_PAGER_", {"border" => "rounded", "padding" => "0 1", "border-foreground" => "212"})
      .arg("content", :string, "Display content to scroll", optional: true)
      .flag("show-line-numbers", :bool, "Show line numbers", default: "true")
      .styles("line-number.", "CONCHULA_PAGER_LINE_NUMBER_", {"foreground" => "237"})
      .flag("soft-wrap", :bool, "Soft wrap lines", default: "true", negatable: true)
      .flag("code-blocks", :string, "How code lines wider than the pager show while wrapping", default: "wrap",
        env: "CONCHULA_PAGER_CODE_BLOCKS", choices: %w(wrap cut scroll box))
      .styles("match.", "CONCHULA_PAGER_MATCH_", {"foreground" => "212", "bold" => "true"})
      .styles("match-highlight.", "CONCHULA_PAGER_MATCH_HIGH_", {"foreground" => "235", "background" => "225", "bold" => "true"})
      .flag("timeout", :duration, "Timeout until command exits", default: "0s", env: "CONCHULA_PAGER_TIMEOUT")
      .styles("help.", "CONCHULA_PAGER_HELP_", {"foreground" => "241"})

    session = app.group("session", "Show the conchula commands of a script in panes")
    session.command("run", "Run a command with its conchula commands in panes") { |v| Commands::Session.run(v) }
      .arg("command", :strings, "Command to run")
      .flag("layout", :string, "Panes, such as row(log, box(menu, title=Menu):40%)", default: "log", env: "CONCHULA_SESSION_LAYOUT")
      .flag("scrollback", :int, "Log lines to keep", default: "10000", env: "CONCHULA_SESSION_SCROLLBACK")
      .styles("border.", "CONCHULA_SESSION_BORDER_", {"foreground" => "240"})
    session.command("start", "Start a session and print the lines that point conchula at it") { |v| Commands::Session.start(v) }
      .flag("layout", :string, "Panes, such as row(log, box(menu, title=Menu):40%)", default: "log", env: "CONCHULA_SESSION_LAYOUT")
      .flag("scrollback", :int, "Log lines to keep", default: "10000", env: "CONCHULA_SESSION_SCROLLBACK")
      .flag("owner", :int, "Process whose end ends the session (default the parent)", default: "0")
      .styles("border.", "CONCHULA_SESSION_BORDER_", {"foreground" => "240"})
    session.command("stop", "End the session CONCHULA_SESSION names") { |v| Commands::Session.stop(v) }
    session.command("serve", "Serve a session on the terminal", hidden: true) { |v| Commands::Session.serve(v) }
      .flag("socket", :string, "Socket to listen on", default: "")
      .flag("layout", :string, "Panes", default: "log")
      .flag("owner", :int, "Process whose end ends the session", default: "0")
      .flag("scrollback", :int, "Log lines to keep", default: "10000")
      .styles("border.", "CONCHULA_SESSION_BORDER_", {"foreground" => "240"})

    app.command("shell", "Run commands from a prompt line with their output in a pager") { |v| Commands::Shell.run(v) }
      .flag("shell", :string, "Shell that runs each command (default $SHELL)", default: "", env: "CONCHULA_SHELL_SHELL")
      .flag("prompt", :string, "Prompt to display", default: "> ", env: "CONCHULA_SHELL_PROMPT")
      .styles("prompt.", "CONCHULA_SHELL_PROMPT_", {"foreground" => "212"})
      .flag("placeholder", :string, "Placeholder value", default: "Type a command, ! for a terminal, / for conchula's", env: "CONCHULA_SHELL_PLACEHOLDER")
      .flag("history", :string, "History file (- for none)", default: "", env: "CONCHULA_SHELL_HISTORY")
      .flag("scrollback", :int, "Output lines to keep", default: "10000", env: "CONCHULA_SHELL_SCROLLBACK")
      .flag("max-lines", :int, "Lines the prompt grows to", default: "10", env: "CONCHULA_SHELL_MAX_LINES")
      .flag("block-height", :int, "Height of a command's output box (0 for none)", default: "15", env: "CONCHULA_SHELL_BLOCK_HEIGHT")
      .flag("fold", :string, "How command output starts: auto boxes it but shows failures whole, all boxes every block, none boxes nothing", default: "auto",
        env: "CONCHULA_SHELL_FOLD", choices: %w(auto all none))
      .flag("border", :string, "Box around the shell", default: "rounded", env: "CONCHULA_SHELL_BORDER",
        choices: %w(rounded thick normal double hidden none))
      .styles("border.", "CONCHULA_SHELL_BORDER_", {"foreground" => "240"})
      .styles("command.", "CONCHULA_SHELL_COMMAND_", {"foreground" => "212", "bold" => "true"})
      .styles("status.", "CONCHULA_SHELL_STATUS_", {"foreground" => "241"})
      .styles("match.", "CONCHULA_SHELL_MATCH_", {"foreground" => "212", "bold" => "true"})
      .styles("match-highlight.", "CONCHULA_SHELL_MATCH_HIGH_", {"foreground" => "235", "background" => "225", "bold" => "true"})

    app.command("term", "Run a program on a terminal in conchula's screen or a session pane") { |v| Commands::TermCommand.run(v) }
      .arg("command", :strings, "Program to run (default $SHELL)", optional: true)
      .flag("scrollback", :int, "Lines of history to keep", default: "10000", env: "CONCHULA_TERM_SCROLLBACK")
      .flag("timeout", :duration, "Timeout until the program is ended", default: "0s", env: "CONCHULA_TERM_TIMEOUT")

    app.command("spin", "Display spinner while running a command") { |v| Commands::Spin.run(v) }
      .arg("command", :strings, "Command to run")
      .flag("show-output", :bool, "Show or pipe output of command during execution (shows both STDOUT and STDERR)", default: "false", env: "CONCHULA_SPIN_SHOW_OUTPUT")
      .flag("show-error", :bool, "Show output of command only if the command fails", default: "false", env: "CONCHULA_SPIN_SHOW_ERROR")
      .flag("show-stdout", :bool, "Show STDOUT output", default: "false", env: "CONCHULA_SPIN_SHOW_STDOUT")
      .flag("show-stderr", :bool, "Show STDERR errput", default: "false", env: "CONCHULA_SPIN_SHOW_STDERR")
      .flag("spinner", :string, "Spinner type", short: 's', default: "dot", env: "CONCHULA_SPIN_SPINNER", type_name: "spinner",
        choices: %w(line dot minidot jump pulse points globe moon monkey meter hamburger))
      .styles("spinner.", "CONCHULA_SPIN_SPINNER_", {"foreground" => "212"})
      .flag("title", :string, "Text to display to user while spinning", default: "Loading...", env: "CONCHULA_SPIN_TITLE")
      .styles("title.", "CONCHULA_SPIN_TITLE_")
      .flag("align", :string, "Alignment of spinner with regard to the title", short: 'a', default: "left", env: "CONCHULA_SPIN_ALIGN", type_name: "align",
        choices: %w(left right))
      .flag("timeout", :duration, "Timeout until spin command aborts", default: "0s", env: "CONCHULA_SPIN_TIMEOUT")
      .flag("padding", :string, "Padding", default: "0 0", group: "Style Flags", env: "CONCHULA_SPIN_PADDING")

    app.command("style", "Apply coloring, borders, spacing to text") { |v| Commands::StyleCommand.run(v) }
      .arg("text", :strings, "Text to which to apply the style", optional: true)
      .flag("trim", :bool, "Trim whitespaces on every input line", default: "false")
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: "CONCHULA_STYLE_STRIP_ANSI")
      .styles(visible: true)

    app.command("table", "Render a table of data") { |v| Commands::Table.run(v) }
      .flag("separator", :string, "Row separator", short: 's', default: ",")
      .flag("columns", :strings, "Column names", short: 'c')
      .flag("widths", :ints, "Column widths", short: 'w')
      .flag("height", :int, "Table height", default: "0")
      .flag("print", :bool, "static print", short: 'p', default: "false")
      .flag("file", :string, "file path", short: 'f', default: "")
      .flag("border", :string, "border style", short: 'b', default: "rounded", choices: %w(rounded thick normal hidden double none inner))
      .flag("show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: "CONCHULA_TABLE_SHOW_HELP")
      .flag("hide-count", :bool, "Hide item count on help keybinds", default: "false", negatable: true, env: "CONCHULA_TABLE_HIDE_COUNT")
      .flag("lazy-quotes", :bool, "If LazyQuotes is true, a quote may appear in an unquoted field and a non-doubled quote may appear in a quoted field", default: "false", env: "CONCHULA_TABLE_LAZY_QUOTES")
      .flag("fields-per-record", :int, "Sets the number of expected fields per record", default: "0", env: "CONCHULA_TABLE_FIELDS_PER_RECORD")
      .styles("border.", "CONCHULA_TABLE_BORDER_")
      .styles("cell.", "CONCHULA_TABLE_CELL_")
      .styles("header.", "CONCHULA_TABLE_HEADER_")
      .styles("selected.", "CONCHULA_TABLE_SELECTED_", {"foreground" => "212"})
      .flag("return-column", :int, "Which column number should be returned instead of whole row as string. Default=0 returns whole Row", short: 'r', default: "0")
      .flag("timeout", :duration, "Timeout until choose returns selected element", default: "0s", env: "CONCHULA_TABLE_TIMEOUT")
      .flag("mouse", :bool, "Pick a row with a click and scroll with the wheel", default: "false", env: "CONCHULA_TABLE_MOUSE")
      .flag("padding", :string, "Padding", default: "0 0", group: "Style Flags", env: "CONCHULA_TABLE_PADDING")

    app.command("write", "Prompt for long-form text") { |v| Commands::Write.run(v) }
      .flag("width", :int, "Text area width (0 for terminal width)", default: "0", env: "CONCHULA_WRITE_WIDTH")
      .flag("height", :int, "Text area height", default: "5", env: "CONCHULA_WRITE_HEIGHT")
      .flag("header", :string, "Header value", default: "", env: "CONCHULA_WRITE_HEADER")
      .flag("placeholder", :string, "Placeholder value", default: "Write something...", env: "CONCHULA_WRITE_PLACEHOLDER")
      .flag("prompt", :string, "Prompt to display", default: "┃ ", env: "CONCHULA_WRITE_PROMPT")
      .flag("show-cursor-line", :bool, "Show cursor line", default: "false", env: "CONCHULA_WRITE_SHOW_CURSOR_LINE")
      .flag("show-line-numbers", :bool, "Show line numbers", default: "false", env: "CONCHULA_WRITE_SHOW_LINE_NUMBERS")
      .flag("value", :string, "Initial value (can be passed via stdin)", default: "", env: "CONCHULA_WRITE_VALUE")
      .flag("char-limit", :int, "Maximum value length (0 for no limit)", default: "0")
      .flag("max-lines", :int, "Maximum number of lines (0 for no limit)", default: "0")
      .flag("show-help", :bool, "Show help key binds", default: "true", negatable: true, env: "CONCHULA_WRITE_SHOW_HELP")
      .flag("cursor.mode", :string, "Cursor mode", default: "blink", env: "CONCHULA_WRITE_CURSOR_MODE", choices: %w(blink hide static))
      .flag("timeout", :duration, "Timeout until choose returns selected element", default: "0s", env: "CONCHULA_WRITE_TIMEOUT")
      .flag("mouse", :bool, "Place the cursor and select with the mouse and scroll with the wheel", default: "false", env: "CONCHULA_WRITE_MOUSE")
      .flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: "CONCHULA_WRITE_STRIP_ANSI")
      .styles("base.", "CONCHULA_WRITE_BASE_")
      .styles("cursor-line-number.", "CONCHULA_WRITE_CURSOR_LINE_NUMBER_", {"foreground" => "7"})
      .styles("cursor-line.", "CONCHULA_WRITE_CURSOR_LINE_")
      .styles("cursor.", "CONCHULA_WRITE_CURSOR_", {"foreground" => "212"})
      .styles("end-of-buffer.", "CONCHULA_WRITE_END_OF_BUFFER_", {"foreground" => "0"})
      .styles("line-number.", "CONCHULA_WRITE_LINE_NUMBER_", {"foreground" => "7"})
      .styles("header.", "CONCHULA_WRITE_HEADER_", {"foreground" => "240"})
      .styles("placeholder.", "CONCHULA_WRITE_PLACEHOLDER_", {"foreground" => "240"})
      .styles("prompt.", "CONCHULA_WRITE_PROMPT_", {"foreground" => "7"})
      .flag("padding", :string, "Padding", default: "0 0", group: "Style Flags", env: "CONCHULA_WRITE_PADDING")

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
      .styles("level.", "CONCHULA_LOG_LEVEL_", {"bold" => "true"})
      .styles("time.", "CONCHULA_LOG_TIME_")
      .styles("prefix.", "CONCHULA_LOG_PREFIX_", {"bold" => "true", "faint" => "true"})
      .styles("message.", "CONCHULA_LOG_MESSAGE_")
      .styles("key.", "CONCHULA_LOG_KEY_", {"faint" => "true"})
      .styles("value.", "CONCHULA_LOG_VALUE_")
      .styles("separator.", "CONCHULA_LOG_SEPARATOR_", {"faint" => "true"})
      .xor("format", "structured")

    app.command("version-check", "Semver check the compatibility version") { |v| Commands::VersionCheck.run(v) }
      .arg("constraint", :string, "Semantic version constraint")

    app
  end
end
