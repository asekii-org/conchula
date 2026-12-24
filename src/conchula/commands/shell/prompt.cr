module Conchula::Commands::Shell
  # The prompt: a text area that grows with its lines, over a line of hints unless the shell's box shows them.
  class Prompt < TUI::Model
    getter area : Widgets::TextArea
    property hint = ""
    property? hint_line = true
    @width = 0

    def initialize(@area : Widgets::TextArea, @hint_style : Style)
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      if msg.is_a?(TUI::ResizeMsg)
        @width = msg.width
        @area.width = msg.width
        @area.height = Math.max(msg.height - (@hint_line ? 1 : 0), 1)
        return nil
      end
      @area.update(msg)
    end

    def view : String
      return @area.view unless @hint_line
      @area.view + "\n" + Ansi.truncate(@hint_style.render(@hint), @width)
    end

    def focused=(value : Bool) : Nil
      value ? @area.focus : @area.blur
    end
  end
end
