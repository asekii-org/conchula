module Conchula::Commands
  # `conchula term`: runs a program on a terminal drawn in conchula's screen, or in a pane of a session.
  module TermCommand
    def self.run(v : CLI::Values) : Nil
      argv = v.strings("command")
      argv = [Conchula.context["SHELL"]?.presence || "/bin/sh"] if argv.empty?
      size = Term.size(STDERR) || {80, 24}
      model = Widgets::Terminal.new(argv, size[0], size[1], history: Math.max(v.int("scrollback"), 0))
      begin
        TUI::Program.new(model, timeout: v.duration("timeout"), alt_screen: true, mouse: true, drag: true,
          self_ending: true).run
      ensure
        model.close
      end
      status = model.status || raise Aborted.new
      code = status.exit_code? || 128 + (status.exit_signal?.try(&.value) || 0)
      raise Exit.new(code) unless code == 0
    end
  end
end
