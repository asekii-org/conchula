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

    @quitting = false
    # Counts in table rows; the viewport holds only the rows in view.
    @scroll = TUI::Scroll.new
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
      when LINE_UP        then move(-1)
      when LINE_DOWN      then move(1)
      when PAGE_UP        then move(-@viewport.height)
      when PAGE_DOWN      then move(@viewport.height)
      when HALF_PAGE_UP   then move(-(@viewport.height // 2))
      when HALF_PAGE_DOWN then move(@viewport.height // 2)
      when GOTO_TOP       then move(-cursor)
      when GOTO_BOTTOM    then move(@rows.size)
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
      move(msg.wheel_lines) if msg.wheel?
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
      (@scroll.offset...@rows.size).find do |i|
        y -= Style.lines(render_row(i))[0].size
        y < 0
      end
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

    private def move(count : Int32) : Nil
      @selection.move(count)
      update_viewport
    end

    # Scrolls to the cursor and renders the rows in view.
    private def update_viewport : Nil
      height = @viewport.height
      lines = [] of String
      if height > 0 && !@rows.empty?
        # A row takes several lines when the cell style has a border or padding.
        @scroll.height = Math.max(1, height // Style.lines(render_row(cursor))[0].size)
        @scroll.size = @rows.size
        @scroll.show(cursor)
        (@scroll.offset...@rows.size).each do |i|
          break if lines.size >= height
          lines.concat(render_row(i).split('\n'))
        end
      end
      @viewport.content = lines.join('\n')
    end
  end
end
