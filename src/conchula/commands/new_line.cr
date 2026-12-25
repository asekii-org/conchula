module Conchula::Commands
  # The key that adds a line where enter submits, shared by the shell's prompt and `conchula write`.
  # :nodoc:
  module NewLine
    KEYS = %w(shift+enter alt+enter ctrl+j)

    # Returns the binding, whose help names a key that reaches programs in the terminal *env* describes.
    def self.binding(env : Context | Hash(String, String) = Conchula.context) : Widgets::Binding
      Widgets::Binding.new(KEYS, shift_enter?(env) ? "shift+enter" : "ctrl+j", "new line")
    end

    # Whether shift+enter can be told from enter. tmux sends a plain enter for it unless it is set up otherwise.
    private def self.shift_enter?(env : Context | Hash(String, String)) : Bool
      return false if env["TMUX"]?.presence
      term = env["TERM"]?
      return false if term && term.starts_with?(/tmux|screen/)
      !TUI::Renderer.keyboard(term)[0].empty?
    end
  end
end
