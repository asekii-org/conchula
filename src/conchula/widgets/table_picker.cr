module Conchula::Widgets
  # The interactive table of `conchula table`: moves a cursor over rows and returns the chosen one.
  class TablePicker < TUI::Model
    NAVIGATE = Binding.new(%w(up down), "↓↑", "navigate")
    SELECT   = Binding.new(%w(enter shift+enter), "enter", "select")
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

    @start = 0
    @end = 0
    @quitting = false
    @viewport : Viewport
    @help = Help.new
    @press = TUI::Press(Int32).new
    @selection : TUI::Selection

    def initialize(@columns : Array(String), @widths : Array(Int32), @rows : Array(Array(String)), *,
                   @header : Style, @cell : Style, @selected_style : Style,
                   height : Int32? = nil, @show_help : Bool = true, @hide_count : Bool = false,
                   @padding : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0})
      @selection = TUI::Selection.new(@rows.size)
      @viewport = Viewport.new(20)
      @viewport.height = height - (headers_view.count('\n') + 1) if height
      update_viewport
    end

    # Returns the index of the row under the cursor, 0 when there are no rows.
    def cursor : Int32
      @selection.cursor || 0
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      case msg
      when TUI::MouseMsg
        return mouse(msg)
      when SELECT
        @selected = @rows[cursor]?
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
      when GOTO_TOP       then move_up(cursor)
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

    def pointer_shape(x : Int32, y : Int32) : VTUtil::PointerShape
      !@quitting && row_at(y) ? VTUtil::PointerShape::Pointer : VTUtil::PointerShape::Default
    end

    private def mouse(msg : TUI::MouseMsg) : TUI::Cmd?
      row = row_at(msg.y)
      clicked = @press.handle(msg, row).clicked?
      case msg.button
      when .wheel_up?   then move_up(1) if cursor > 0
      when .wheel_down? then move_down(1) if cursor < @rows.size - 1
      end
      return nil unless clicked && row
      @selection.move_to(row)
      @selected = @rows[row]
      @quitting = true
      TUI::QUIT
    end

    # The index of the row drawn at view row *y*, or nil.
    private def row_at(y : Int32) : Int32?
      y -= @padding[0] + Style.lines(headers_view)[0].size
      return nil unless 0 <= y < @viewport.height
      line = y + @viewport.y_offset
      (@start...@end).each do |i|
        line -= Style.lines(render_row(i))[0].size
        return i if line < 0
      end
      nil
    end

    private def count_view : String
      return "" if @hide_count
      digits = Math.max(1, @rows.size.to_s.size)
      Help::DESC.render("#{(cursor + 1).to_s.rjust(digits)}/#{@rows.size}#{Help::SHORT_SEPARATOR}")
    end

    private def headers_view : String
      cells = @columns.each_with_index.compact_map do |title, i|
        w = @widths[i]
        next if w <= 0
        @header.render(fit(title, w))
      end.to_a
      Conchula.join_horizontal(Pos::TOP, cells)
    end

    private def render_row(r : Int32) : String
      cells = @rows[r].each_with_index.compact_map do |value, i|
        w = @widths[i]? || 0
        next if w <= 0
        @cell.render(fit(value, w))
      end.to_a
      row = Conchula.join_horizontal(Pos::TOP, cells)
      r == cursor ? @selected_style.render(row) : row
    end

    private def fit(text : String, width : Int32) : String
      Style.new.width(width).max_width(width).inline.render(Ansi.truncate(text, width, "…"))
    end

    private def update_viewport : Nil
      h = @viewport.height
      @start = (cursor - h).clamp(0, cursor)
      @end = clamp(cursor + h, cursor, @rows.size)
      @viewport.content = (@start...@end).join('\n') { |i| render_row(i) }
    end

    private def move_up(n : Int32) : Nil
      h = @viewport.height
      @selection.move(-n)
      offset = @viewport.y_offset
      if @start == 0
        offset = clamp(offset, 0, cursor)
      elsif @start < h
        offset = clamp(clamp(offset + n, 0, cursor), 0, h)
      elsif offset >= 1
        offset = clamp(offset + n, 1, h)
      end
      @viewport.y_offset = offset
      update_viewport
    end

    private def move_down(n : Int32) : Nil
      h = @viewport.height
      @selection.move(n)
      update_viewport
      offset = @viewport.y_offset
      if @end == @rows.size && offset > 0
        offset = clamp(offset - n, 1, h)
      elsif cursor > (@end - @start) // 2 && offset > 0
        offset = clamp(offset - n, 1, cursor)
      elsif offset > 1
      elsif cursor > offset + h - 1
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
