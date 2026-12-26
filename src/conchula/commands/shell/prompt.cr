module Conchula::Commands::Shell
  # The inline prompt and the hints its footer or border shows.
  class Prompt < TUI::Model
    getter area : Widgets::TextArea
    property hint = ""
    # Shown at the right of the unframed shell's footer, as far as there is room.
    property status = [] of Widgets::StatusLine::Segment

    def initialize(@area : Widgets::TextArea)
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      @area.update(msg)
    end

    def view : String
      @area.view
    end

    def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
      @area.pointer_shape(x, y)
    end

    def focused=(value : Bool) : Nil
      value ? @area.focus : @area.blur
    end
  end
end
