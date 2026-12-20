module Gum::Widgets
  # Scrolls a range of pre-rendered lines with a vertical offset.
  class Viewport
    getter height : Int32
    getter y_offset : Int32 = 0
    getter lines : Array(String) = [] of String

    def initialize(@height : Int32)
    end

    def height=(h : Int32) : Nil
      @height = h
      self.y_offset = @y_offset
    end

    # Replaces the content with *text*.
    def content=(text : String) : Nil
      @lines = text.split('\n')
      @lines.clear if @lines.size == 1 && Ansi.width(@lines[0]) == 0
      self.y_offset = @y_offset
    end

    def y_offset=(n : Int32) : Nil
      @y_offset = n.clamp(0, max_y_offset)
    end

    def max_y_offset : Int32
      Math.max(0, @lines.size - @height)
    end

    def at_top? : Bool
      @y_offset <= 0
    end

    def at_bottom? : Bool
      @y_offset >= max_y_offset
    end

    # Returns the lines between the offset and the height.
    def visible_lines : Array(String)
      return [] of String if @height <= 0
      top = Math.min(@y_offset, @lines.size)
      bottom = (top + @height).clamp(top, @lines.size)
      @lines[top...bottom]
    end

    def view : String
      visible_lines.join('\n')
    end

    # Returns the visible lines cut to *width* and padded to *width* by `#height` cells; empty when either is 0.
    def framed_view(width : Int32) : String
      return "" if width <= 0 || @height <= 0
      lines = visible_lines
      if @lines.any? { |l| Ansi.width(l) > width }
        lines = lines.map { |l| Ansi.cut(l, 0, width) }
      end
      Style.new.width(width).height(@height).render(lines.join('\n'))
    end

    def scroll_up(n : Int32) : Nil
      self.y_offset = @y_offset - n unless at_top?
    end

    def scroll_down(n : Int32) : Nil
      self.y_offset = @y_offset + n unless at_bottom?
    end

    def goto_top : Nil
      self.y_offset = 0
    end

    def goto_bottom : Nil
      self.y_offset = max_y_offset
    end
  end

  # The interactive table of `gum table`: moves a cursor over rows and returns the chosen one.
  class TablePicker < TUI::Model
    NAVIGATE = Binding.new(%w(up down), "↓↑", "navigate")
    SELECT   = Binding.new(%w(enter), "enter", "select")
    QUIT     = Binding.new(%w(esc ctrl+q q), "esc", "quit")
    ABORT    = Binding.new(%w(ctrl+c), "ctrl+c", "abort")

    LINE_UP        = Binding.new(%w(up k))
    LINE_DOWN      = Binding.new(%w(down j))
    PAGE_UP        = Binding.new(%w(b pgup))
    PAGE_DOWN      = Binding.new(%w(f pgdown space))
    HALF_PAGE_UP   = Binding.new(%w(u ctrl+u))
    HALF_PAGE_DOWN = Binding.new(%w(d ctrl+d))
    GOTO_TOP       = Binding.new(%w(home g))
    GOTO_BOTTOM    = Binding.new(%w(end G))

    # The chosen row, or nil when the user quit without choosing.
    getter selected : Array(String)? = nil
    getter cursor : Int32 = 0

    @start = 0
    @end = 0
    @quitting = false
    @viewport : Viewport
    @help = Help.new

    def initialize(@columns : Array(String), @widths : Array(Int32), @rows : Array(Array(String)), *,
                   @header : Style, @cell : Style, @selected_style : Style,
                   height : Int32? = nil, @show_help : Bool = true, @hide_count : Bool = false,
                   @padding : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0})
      @viewport = Viewport.new(20)
      @viewport.height = height - Style.lines(headers_view).size if height
      update_viewport
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      case msg
      when SELECT
        @selected = @rows[@cursor]?
        @quitting = true
        return TUI::QUIT
      when QUIT
        @quitting = true
        return TUI::QUIT
      when ABORT
        @quitting = true
        return TUI::INTERRUPT
      when LINE_UP        then move_up(1)
      when LINE_DOWN      then move_down(1)
      when PAGE_UP        then move_up(@viewport.height)
      when PAGE_DOWN      then move_down(@viewport.height)
      when HALF_PAGE_UP   then move_up(@viewport.height // 2)
      when HALF_PAGE_DOWN then move_down(@viewport.height // 2)
      when GOTO_TOP       then move_up(@cursor)
      when GOTO_BOTTOM    then move_down(@rows.size)
      end
      nil
    end

    def view : String
      return "" if @quitting
      s = headers_view + "\n" + @viewport.view
      if @show_help
        s += "\n" + count_view + @help.short_view([NAVIGATE, SELECT, QUIT])
      end
      Style.new.padding(*@padding).render(s)
    end

    private def count_view : String
      return "" if @hide_count
      digits = Math.max(1, @rows.size.to_s.size)
      Help::DESC.render("#{(@cursor + 1).to_s.rjust(digits)}/#{@rows.size}#{Help::SHORT_SEPARATOR}")
    end

    private def headers_view : String
      cells = @columns.each_with_index.compact_map do |title, i|
        w = @widths[i]
        next if w <= 0
        @header.render(fit(title, w))
      end.to_a
      Gum.join_horizontal(Pos::TOP, cells)
    end

    private def render_row(r : Int32) : String
      cells = @rows[r].each_with_index.compact_map do |value, i|
        w = @widths[i]? || 0
        next if w <= 0
        @cell.render(fit(value, w))
      end.to_a
      row = Gum.join_horizontal(Pos::TOP, cells)
      r == @cursor ? @selected_style.render(row) : row
    end

    private def fit(text : String, width : Int32) : String
      Style.new.width(width).max_width(width).inline.render(Ansi.truncate(text, width, "…"))
    end

    private def update_viewport : Nil
      h = @viewport.height
      @start = @cursor >= 0 ? (@cursor - h).clamp(0, @cursor) : 0
      @end = clamp(@cursor + h, @cursor, @rows.size)
      @viewport.content = (@start...@end).map { |i| render_row(i) }.join('\n')
    end

    private def move_up(n : Int32) : Nil
      h = @viewport.height
      @cursor = clamp(@cursor - n, 0, @rows.size - 1)
      offset = @viewport.y_offset
      if @start == 0
        offset = clamp(offset, 0, @cursor)
      elsif @start < h
        offset = clamp(clamp(offset + n, 0, @cursor), 0, h)
      elsif offset >= 1
        offset = clamp(offset + n, 1, h)
      end
      @viewport.y_offset = offset
      update_viewport
    end

    private def move_down(n : Int32) : Nil
      h = @viewport.height
      @cursor = clamp(@cursor + n, 0, @rows.size - 1)
      update_viewport
      offset = @viewport.y_offset
      if @end == @rows.size && offset > 0
        offset = clamp(offset - n, 1, h)
      elsif @cursor > (@end - @start) // 2 && offset > 0
        offset = clamp(offset - n, 1, @cursor)
      elsif offset > 1
      elsif @cursor > offset + h - 1
        offset = clamp(offset + 1, 0, 1)
      end
      @viewport.y_offset = offset
    end

    # Go's generic clamp: swaps the bounds when *high* is below *low*.
    private def clamp(v : Int32, low : Int32, high : Int32) : Int32
      low, high = high, low if high < low
      Math.min(high, Math.max(low, v))
    end
  end
end
