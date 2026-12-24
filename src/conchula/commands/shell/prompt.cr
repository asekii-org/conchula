module Conchula::Commands::Shell
  # The prompt: a text area that grows with its lines, over a line of hints unless the shell's box shows them.
  class Prompt < TUI::Model
    getter area : Widgets::TextArea
    property hint = ""
    property? hint_line = true
    # Shown at the right of the line of hints, as far as there is room.
    property status = [] of Widgets::StatusLine::Segment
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
      hint = Widgets::StatusLine::Segment.new(@hint, @hint_style, Int32::MAX)
      @area.view + "\n" + Widgets::StatusLine.new(left: [hint], right: @status).view(@width)
    end

    def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
      return Tesserula::PointerShape::Default if @hint_line && y >= @area.height
      @area.pointer_shape(x, y)
    end

    def focused=(value : Bool) : Nil
      value ? @area.focus : @area.blur
    end
  end
end
