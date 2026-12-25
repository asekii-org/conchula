module Conchula
  CLI.declare TermCommand, "Run a program on a terminal in conchula's screen or a session pane", command: "term" do
    key_map
    arg("command", :strings, "Program to run (default $SHELL)", optional: true)
    flag("scrollback", :int, "Lines of history to keep", default: "10000", env: true)
    flag("timeout", :duration, "Timeout until the program is ended", default: "0s", env: true)

    # Runs *command* on a terminal in conchula's screen and returns its exit status.
    #
    # ```
    # status = Conchula.term(%w[htop])
    # ```
    #
    # An empty *command* runs the user's shell. Raises `TimedOut` after *timeout*
    # and `Aborted` when the screen closes before the program ends.
    def term(command : Enumerable(String) = [] of String) : Int32
      Commands::TermCommand.status(command.to_a, settings)
    end
  end
end

module Conchula::Commands
  # `conchula term`: runs a program on a terminal drawn in conchula's screen, or in a pane of a session.
  module TermCommand
    def self.run(v : CLI::Values) : Nil
      code = status(v.strings("command"), Settings.new(v))
      raise Exit.new(code) unless code == 0
    end

    # :nodoc:
    def self.status(argv : Array(String), settings : Settings) : Int32
      argv = [Conchula.context.shell] if argv.empty?
      size = Term.size(STDERR) || {80, 24}
      model = Widgets::Terminal.new(argv, size[0], size[1], history: Math.max(settings.scrollback, 0))
      begin
        TUI::Program.new(model, timeout: settings.timeout, alt_screen: true, mouse: true, drag: true, hover: true,
          self_ending: true).run
      ensure
        model.close
      end
      Term.exit_code(model.status || raise Aborted.new)
    end
  end
end
