module Conchula::Commands
  # :nodoc:
  # The padding, header and help lines around a prompt.
  struct Frame
    def initialize(@padding : {Int32, Int32, Int32, Int32}, @header : String = "", @header_style : Style = Style.new)
    end

    # Rows above the body.
    def top : Int32
      @padding[0] + @header_style.rows(@header)
    end

    # Columns left of the body.
    def left : Int32
      @padding[3]
    end

    # Columns the frame takes from the terminal.
    def width : Int32
      @padding[1] + @padding[3]
    end

    # Rows the frame takes from the terminal, help not counted.
    def height : Int32
      top + @padding[2]
    end

    # *msg* with its position counted from the body's top left corner.
    def local(msg : TUI::MouseMsg) : TUI::MouseMsg
      msg.at(msg.x - left, msg.y - top)
    end

    # *body* below the header, with *help* after a blank line.
    def render(body : Array(String), help : String? = nil) : String
      parts = [] of String
      parts << @header_style.render(@header) unless @header.empty?
      parts.concat(body)
      parts << "" << help if help
      Style.new.padding(*@padding).render(Conchula.join_vertical(Pos::LEFT, parts))
    end
  end
end
