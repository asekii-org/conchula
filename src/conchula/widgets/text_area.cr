module Conchula::Widgets
  # A multi-line text editor with soft wrapping, line numbers and a scrolling view.
  class TextArea
    MIN_HEIGHT        =     1
    DEFAULT_MAX_WIDTH =   500
    MAX_LINES         = 10000

    CHARACTER_FORWARD    = Binding.new(%w(right ctrl+f))
    CHARACTER_BACKWARD   = Binding.new(%w(left ctrl+b))
    WORD_FORWARD         = Binding.new(%w(alt+right ctrl+right alt+f))
    WORD_BACKWARD        = Binding.new(%w(alt+left ctrl+left alt+b))
    LINE_NEXT            = Binding.new(%w(down ctrl+n))
    LINE_PREVIOUS        = Binding.new(%w(up ctrl+p))
    DELETE_WORD_BACKWARD = Binding.new(%w(alt+backspace ctrl+backspace ctrl+w))
    DELETE_WORD_FORWARD  = Binding.new(%w(alt+delete ctrl+delete alt+d))
    DELETE_AFTER_CURSOR  = Binding.new(%w(ctrl+k))
    DELETE_BEFORE_CURSOR = Binding.new(%w(ctrl+u))
    DELETE_CHAR_BACKWARD = Binding.new(%w(backspace ctrl+h))
    DELETE_CHAR_FORWARD  = Binding.new(%w(delete ctrl+d))
    LINE_START           = Binding.new(%w(home ctrl+a))
    LINE_END             = Binding.new(%w(end ctrl+e))
    PAGE_UP              = Binding.new(%w(pgup))
    PAGE_DOWN            = Binding.new(%w(pgdown))
    PASTE                = Binding.new(%w(ctrl+v))
    INPUT_BEGIN          = Binding.new(%w(alt+< ctrl+home))
    INPUT_END            = Binding.new(%w(alt+> ctrl+end))
    CAPITALIZE_WORD      = Binding.new(%w(alt+c))
    LOWERCASE_WORD       = Binding.new(%w(alt+l))
    UPPERCASE_WORD       = Binding.new(%w(alt+u))
    TRANSPOSE_BACKWARD   = Binding.new(%w(ctrl+t))
    COPY                 = Binding.new(%w(alt+w))
    CUT                  = Binding.new(%w(ctrl+x))
    UNDO                 = Binding.new(%w(ctrl+z ctrl+_ ctrl+/))
    REDO                 = Binding.new(%w(ctrl+y alt+z))

    # Cursor moves, which keys with shift make into selections.
    enum Move
      CharLeft
      CharRight
      LineUp
      LineDown
      LineStart
      LineEnd
      WordLeft
      WordRight
      InputBegin
      InputEnd
    end

    # The keys that select, and the move each makes while the other end of the selection stays.
    SELECT_KEYS = {
      "shift+left" => Move::CharLeft, "shift+right" => Move::CharRight, "shift+up" => Move::LineUp,
      "shift+down" => Move::LineDown, "shift+home" => Move::LineStart, "shift+end" => Move::LineEnd,
      "alt+shift+left" => Move::WordLeft, "alt+shift+right" => Move::WordRight,
      "ctrl+shift+left" => Move::WordLeft, "ctrl+shift+right" => Move::WordRight,
      "ctrl+shift+home" => Move::InputBegin, "ctrl+shift+end" => Move::InputEnd,
    }

    # The keys that move the cursor without selecting.
    MOVES = [
      {CHARACTER_BACKWARD, Move::CharLeft}, {CHARACTER_FORWARD, Move::CharRight},
      {LINE_PREVIOUS, Move::LineUp}, {LINE_NEXT, Move::LineDown},
      {LINE_START, Move::LineStart}, {LINE_END, Move::LineEnd},
      {WORD_BACKWARD, Move::WordLeft}, {WORD_FORWARD, Move::WordRight},
      {INPUT_BEGIN, Move::InputBegin}, {INPUT_END, Move::InputEnd},
    ]

    WHEEL_ROWS = 3

    # Styles of the parts of the editor; the `computed_*` styles inherit `base`.
    record Styles,
      base : Style = Style.new,
      text : Style = Style.new,
      line_number : Style = Style.new.foreground("7"),
      cursor_line_number : Style = Style.new.foreground("240"),
      cursor_line : Style = Style.new.background("0"),
      end_of_buffer : Style = Style.new.foreground("0"),
      placeholder : Style = Style.new.foreground("240"),
      prompt : Style = Style.new.foreground("7"),
      selection : Style = Style.new.reverse do
      def computed_cursor_line : Style
        cursor_line.inherit(base).inline
      end

      def computed_cursor_line_number : Style
        cursor_line_number.inherit(cursor_line).inherit(base).inline
      end

      def computed_end_of_buffer : Style
        end_of_buffer.inherit(base).inline
      end

      def computed_line_number : Style
        line_number.inherit(base).inline
      end

      def computed_placeholder : Style
        placeholder.inherit(base).inline
      end

      def computed_prompt : Style
        prompt.inherit(base).inline
      end

      def computed_text : Style
        text.inherit(base).inline
      end
    end

    # Position of the cursor within its soft-wrapped line.
    record LineInfo, width : Int32 = 0, char_width : Int32 = 0, height : Int32 = 0, start_column : Int32 = 0,
      column_offset : Int32 = 0, row_offset : Int32 = 0, char_offset : Int32 = 0

    property prompt : String = "┃ "
    # Whether rows past the end of the text show the prompt too.
    property? prompt_past_end : Bool = true
    property placeholder : String = ""
    property? show_line_numbers : Bool = true
    property end_of_buffer_character : Char = ' '
    property char_limit : Int32 = 0
    property max_height : Int32 = 99
    property max_width : Int32 = DEFAULT_MAX_WIDTH
    property styles : Styles = Styles.new
    property insert_newline : Binding = Binding.new(%w(enter ctrl+m shift+enter))
    getter cursor : Cursor
    getter width : Int32 = 0
    getter height : Int32 = 0
    getter row : Int32 = 0
    getter col : Int32 = 0
    getter? focused : Bool = false
    # Whether long lines wrap; when they do not, the view scrolls sideways to the cursor.
    getter? soft_wrap : Bool = true
    @x_offset = 0
    # The end of the selection the cursor moved away from, as a line and a character; the cursor is the other.
    @anchor : {Int32, Int32}? = nil
    @selecting = TUI::TextSelection({Int32, Int32}).new
    @edge = TUI::EdgeScroll.new

    # Lines are shared with the states in `@history`: an edit puts a new line in place, never writes into one.
    @value : Array(Array(Char)) = [[] of Char]
    @history = EditHistory.new
    @last_char_offset = 0
    @y_offset = 0
    @vp_width = 0
    @vp_lines = [] of String
    # The rows of each line at the current width, by the line's identity.
    @wrap_cache : Hash(Array(Char), Array(Array(Char))) = ({} of Array(Char) => Array(Array(Char))).compare_by_identity

    def initialize(@cursor : Cursor = Cursor.new)
      self.height = 6
      self.width = 40
    end

    # Returns the text, lines joined with newlines.
    def value : String
      @value.join('\n', &.join)
    end

    # Replaces the text with *text*, moves the cursor to its end and forgets the undo steps.
    def value=(text : String) : Nil
      reset
      insert(text)
      follow_x
    end

    # Replaces the text with *text* and moves the cursor to its end, as an edit that can be undone.
    def replace(text : String) : Nil
      before = state
      clear_text
      insert(text)
      @history.record(:other, before, state)
      follow_x
    end

    def soft_wrap=(value : Bool) : Nil
      @soft_wrap = value
      @wrap_cache.clear
      @x_offset = 0
      follow_x
    end

    # Returns the number of lines the text takes on screen, wrapped lines counting each of their rows.
    def rows : Int32
      @value.sum { |l| wrapped(l).size }
    end

    # Returns the line the cursor is on, from 0.
    def line : Int32
      @row
    end

    # Returns the text before the cursor.
    def text_before : String
      String.build do |io|
        @value.each(within: 0...@row) { |line| io << line.join << '\n' }
        io << @value[@row][0, @col].join
      end
    end

    # Returns the character after the cursor, or nil at the end of the text.
    def char_after : Char?
      @value[@row][@col]? || (@row + 1 < @value.size ? '\n' : nil)
    end

    # Returns the number of cells the text takes, newlines counting one each.
    def length : Int32
      @value.sum { |r| UnicodeUtil::Cells.of(r.join) } + @value.size - 1
    end

    def focus : TUI::Cmd?
      @focused = true
      @cursor.focus
    end

    def blur : Nil
      @focused = false
      @selecting.clear
      @edge.stop
      @cursor.blur
    end

    # Removes the text and forgets the undo steps.
    def reset : Nil
      clear_text
      @history.clear
    end

    private def clear_text : Nil
      @anchor = nil
      @value = [[] of Char]
      @row = 0
      @y_offset = 0
      self.cursor_column = 0
    end

    # Sets the total width: the prompt, line numbers and frame of `Styles#base` take their share first.
    def width=(w : Int32) : Nil
      prompt_width = UnicodeUtil::Cells.of(@prompt)
      outer = @styles.base.horizontal_frame_size
      inner = prompt_width
      inner += digits(@max_height) + 2 if @show_line_numbers
      input_width = Math.max(w, inner + outer + 1)
      input_width = Math.min(input_width, @max_width) if @max_width > 0
      @vp_width = input_width - outer
      width = input_width - outer - inner
      @wrap_cache.clear if width != @width
      @width = width
    end

    def height=(h : Int32) : Nil
      @height = @max_height > 0 ? h.clamp(MIN_HEIGHT, @max_height) : Math.max(h, MIN_HEIGHT)
      # A taller area shows the lines above it held back.
      @y_offset = Math.min(@y_offset, Math.max(0, rows - @height))
      reposition_view
    end

    # Returns the selected span as the line and character it starts at and the line and character it ends before,
    # or nil when nothing is selected.
    def selection : {Int32, Int32, Int32, Int32}?
      anchor = @anchor || return nil
      a = anchor
      c = {@row, @col}
      return nil if a == c
      a, c = c, a if (c <=> a) < 0
      {a[0], a[1], c[0], c[1]}
    end

    # Returns the selected text, or nil when nothing is selected.
    def selected : String?
      r0, c0, r1, c1 = selection || return nil
      return @value[r0][c0...c1].join if r0 == r1
      String.build do |io|
        io << @value[r0][c0..].join
        (r0 + 1...r1).each { |r| io << '\n' << @value[r].join }
        io << '\n' << @value[r1][0, c1].join
      end
    end

    # Selects line *r0*'s character *c0* to line *r1*'s character *c1*, the cursor at the end.
    def select_range(r0 : Int32, c0 : Int32, r1 : Int32, c1 : Int32) : Nil
      r0 = r0.clamp(0, @value.size - 1)
      r1 = r1.clamp(0, @value.size - 1)
      @anchor = {r0, c0.clamp(0, @value[r0].size)}
      @row = r1
      self.cursor_column = c1
      reposition_view
    end

    # Drops the selection, keeping the text.
    def clear_selection : Nil
      @anchor = nil
    end

    # Deletes the selected text and puts the cursor where it was; returns whether there was any.
    def delete_selection : Bool
      r0, c0, r1, c1 = selection || return false
      @value[r0] = @value[r0][0, c0] + @value[r1][c1..]
      (r1 - r0).times { @value.delete_at(r0 + 1) }
      @row = r0
      self.cursor_column = c0
      @anchor = nil
      true
    end

    # Inserts *text* at the cursor as typed input: sanitized and cut to the character limit.
    def insert(text : String) : Nil
      chars = sanitize(text)
      if @char_limit > 0
        avail = @char_limit - length
        return if avail <= 0
        chars = chars[0, avail] if avail < chars.size
      end
      lines = [[] of Char]
      chars.each { |c| c == '\n' ? lines << [] of Char : lines.last << c }
      if @value.size + lines.size - 1 > MAX_LINES
        lines = lines[0, Math.max(0, MAX_LINES - @value.size + 1)]
      end
      return if lines.empty?

      current = @value[@row]
      tail = current[@col..]
      @value[@row] = current[0, @col] + lines[0]
      @col += lines[0].size
      lines[1..].each do |l|
        @row += 1
        @value.insert(@row, l)
        @col = l.size
      end
      @value[@row] = @value[@row] + tail
      self.cursor_column = @col
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      unless @focused
        @cursor.blur
        return nil
      end
      old_row, old_col = cursor_line_number, @col
      cmd = nil
      case msg
      when TUI::PasteMsg, TextInput::ClipboardMsg
        before = state
        delete_selection
        insert(msg.text)
        @history.record(:other, before, state)
      when TUI::KeyMsg
        case msg
        when UNDO then @history.undo(state).try { |s| restore(s) }
        when REDO then @history.redo(state).try { |s| restore(s) }
        else
          before = state
          split = selection ? true : word_start?(msg)
          cmd = handle_key(msg)
          @history.record(edit_kind(msg), before, state, split: split)
        end
      when TUI::MouseMsg
        cmd = mouse(msg)
      when TUI::EdgeScroll::TickMsg
        cmd = @edge.update(msg) { |rows| drag_past_edge(rows) }
      end

      set_content(render_content)
      cursor_cmd = @cursor.update(msg)
      if (cursor_line_number != old_row || @col != old_col) && @cursor.mode.blink?
        cursor_cmd = @cursor.reset_blink
      end
      reposition_view
      follow_x
      TUI.batch(cmd, cursor_cmd)
    end

    def view : String
      if value.empty? && @row == 0 && @col == 0 && !@placeholder.empty?
        set_content(placeholder_view)
      else
        set_content(render_content)
      end
      @styles.base.render(viewport_view)
    end

    def pointer_shape(x : Int32, y : Int32) : VTUtil::PointerShape
      VTUtil::PointerShape::Text
    end

    private def state : EditHistory::State
      EditHistory::State.new(@value.dup, @row, @col)
    end

    private def restore(state : EditHistory::State) : Nil
      @anchor = nil
      @value = state.lines.dup
      @row = state.row
      self.cursor_column = state.col
    end

    private def edit_kind(msg : TUI::KeyMsg) : EditHistory::Kind
      case msg
      when DELETE_CHAR_BACKWARD, DELETE_CHAR_FORWARD then EditHistory::Kind::Delete
      when @insert_newline                           then EditHistory::Kind::Other
      else
        msg.key.text.empty? || msg.key.ctrl? || msg.key.alt? ? EditHistory::Kind::Other : EditHistory::Kind::Type
      end
    end

    # Returns whether typing *msg* starts a word, which undoes on its own.
    private def word_start?(msg : TUI::KeyMsg) : Bool
      return false if @col == 0 || msg.key.text.blank?
      @value[@row][@col - 1]?.try(&.whitespace?) || false
    end

    private def handle_key(msg : TUI::KeyMsg) : TUI::Cmd?
      if move = SELECT_KEYS[msg.key.to_s]?
        @anchor ||= {@row, @col}
        move(move)
        return nil
      end
      if selection
        case msg
        when COPY
          return copy
        when CUT
          cmd = copy
          delete_selection
          return cmd
        when DELETE_CHAR_BACKWARD, DELETE_CHAR_FORWARD
          delete_selection
          return nil
        when @insert_newline
          delete_selection
        else
          # Typing replaces the selection; any other key drops it.
          msg.key.text.empty? || msg.key.ctrl? || msg.key.alt? ? clear_selection : delete_selection
        end
      end
      @anchor = nil
      line = @value[@row]
      case msg
      when DELETE_AFTER_CURSOR
        @col = @col.clamp(0, line.size)
        if @col >= line.size
          merge_line_below(@row)
        else
          @value[@row] = line[0, @col]
          self.cursor_column = @value[@row].size
        end
      when DELETE_BEFORE_CURSOR
        @col = @col.clamp(0, line.size)
        if @col <= 0
          merge_line_above(@row)
        else
          @value[@row] = line[@col..]
          self.cursor_column = 0
        end
      when DELETE_CHAR_BACKWARD
        @col = @col.clamp(0, line.size)
        if @col <= 0
          merge_line_above(@row)
        elsif !line.empty?
          from = UnicodeUtil::Cells.cluster_before(line, @col)
          @value[@row] = line[0, from] + line[@col..]
          self.cursor_column = from
        end
      when DELETE_CHAR_FORWARD
        line = @value[@row] = line[0, @col] + line[UnicodeUtil::Cells.cluster_after(line, @col)..] if @col < line.size
        merge_line_below(@row) if @col >= line.size
      when DELETE_WORD_BACKWARD
        @col <= 0 ? merge_line_above(@row) : delete_word_left
      when DELETE_WORD_FORWARD
        @col = @col.clamp(0, line.size)
        @col >= line.size ? merge_line_below(@row) : delete_word_right
      when @insert_newline
        return nil if at_content_limit?
        @col = @col.clamp(0, line.size)
        split_line(@row, @col)
      when PASTE          then return Clipboard.paste_cmd
      when PAGE_UP        then page_up
      when PAGE_DOWN      then page_down
      when LOWERCASE_WORD then word_right { |_, i| change_char(i, &.downcase) }
      when UPPERCASE_WORD then word_right { |_, i| change_char(i, &.upcase) }
      when CAPITALIZE_WORD
        word_right { |n, i| change_char(i, &.titlecase) if n == 0 }
      when TRANSPOSE_BACKWARD then transpose_left
      else
        if found = MOVES.find { |(binding, _)| binding === msg }
          move(found[1])
        else
          insert(msg.key.text)
        end
      end
      nil
    end

    private def move(move : Move) : Nil
      case move
      in .char_left?  then character_left(false)
      in .char_right? then character_right
      in .line_up?    then cursor_line_relative(-1)
      in .line_down?  then cursor_line_relative(1)
      in .line_start? then self.cursor_column = 0
      in .line_end?   then self.cursor_column = @value[@row].size
      in .word_left?  then word_left
      in .word_right? then word_right { }
      in .input_begin?
        @row = 0
        self.cursor_column = 0
      in .input_end?
        @row = @value.size - 1
        self.cursor_column = @value[@row].size
      end
      reposition_view
    end

    # Returns the command that puts the selected text on the clipboard.
    private def copy : TUI::Cmd?
      text = selected || return nil
      Clipboard.copy_cmd(text)
    end

    # A press places the cursor and starts a selection, a second selects the word there and a third the line; a
    # drag moves the cursor end, and letting go copies what is selected.
    private def mouse(msg : TUI::MouseMsg) : TUI::Cmd?
      if msg.wheel?
        lines = msg.wheel_lines
        scroll(lines * WHEEL_ROWS) unless lines == 0
        return nil
      end

      y = msg.y - @styles.base.frame_top
      if msg.press?
        @selecting.place(@anchor || {@row, @col}) if msg.shift?
        # A drag that starts in the first row must not scroll at once.
        @edge.margin = y <= 0 ? 0 : 1
      end
      result = @selecting.handle(msg, position_in_view(msg.x, y)) { |position, unit| unit_around(position, unit) }
      case result
      in .ignored? then nil
      in .started?
        show_selection
        nil
      in .extended?
        show_selection
        @edge.drag(msg.at(msg.x, y), @height + @edge.margin) if msg.motion?
      in .finished?, .clicked?
        @edge.stop
        copy
      end
    end

    # Scrolls by *rows* and extends the selection to the row now under the pointer.
    private def drag_past_edge(rows : Int32) : Nil
      scroll(rows)
      @selecting.drag_to(position_in_view(@edge.x, @edge.y)) { |position, unit| unit_around(position, unit) }
      show_selection
    end

    private def show_selection : Nil
      anchor = @selecting.anchor
      head = @selecting.head
      select_range(anchor[0], anchor[1], head[0], head[1]) if anchor && head
    end

    # Returns the start and end of the *unit* around *position*. A word is a run without whitespace.
    private def unit_around(position : {Int32, Int32}, unit : TUI::TextSelection::Unit) : { {Int32, Int32}, {Int32, Int32} }
      row, col = position
      line = @value[row]
      case unit
      in .char? then {position, position}
      in .line? then { {row, 0}, {row, line.size} }
      in .word?
        from = to = col
        while from > 0 && !line[from - 1].whitespace?
          from -= 1
        end
        while to < line.size && !line[to].whitespace?
          to += 1
        end
        { {row, from}, {row, to} }
      end
    end

    # Returns the position under column *x* of the view and row *y* of the text shown, the nearest row
    # when *y* is outside.
    private def position_in_view(x : Int32, y : Int32) : {Int32, Int32}
      position_at(x, y.clamp(0, Math.max(1, @height) - 1) + @styles.base.frame_top)
    end

    # The view always follows the cursor, so the cursor moves along when it would leave the view.
    # The rows drawn below the text don't count as something to scroll to.
    private def scroll(delta : Int32) : Nil
      scroll_to(Math.min(@y_offset + delta, Math.max(0, rows - @height)))
      row = cursor_line_number
      kept = row.clamp(@y_offset, @y_offset + Math.max(1, @height) - 1)
      return if kept == row
      @anchor = nil unless @selecting.dragging?
      cursor_line_relative(kept - row)
    end

    # Returns the line and character under cell *x*, *y* of the view, the nearest one off the text.
    private def position_at(x : Int32, y : Int32) : {Int32, Int32}
      base = @styles.base
      x -= base.frame_left + UnicodeUtil::Cells.of(@prompt)
      x -= digits(@max_height) + 2 if @show_line_numbers
      y -= base.frame_top
      target = Math.max(x, 0) + @x_offset
      visual = Math.max(y, 0) + @y_offset
      @value.each_with_index do |line, r|
        start = 0
        segments = wrapped(line)
        segments.each_with_index do |segment, i|
          if visual == 0
            last = i == segments.size - 1 ? line.size : start + segment.size - 1
            cells = 0
            segment.each_with_index do |c, j|
              w = UnicodeUtil::Cells.of(c.to_s)
              return {r, Math.min(start + j, last)} if target < cells + w
              cells += w
            end
            return {r, last}
          end
          visual -= 1
          start += segment.size
        end
      end
      {@value.size - 1, @value.last.size}
    end

    private def cursor_column=(col : Int32) : Nil
      @col = col.clamp(0, @value[@row].size)
      @last_char_offset = 0
    end

    private def at_content_limit? : Bool
      @max_height > 0 && @value.size >= @max_height
    end

    private def sanitize(text : String) : Array(Char)
      chars = [] of Char
      prev_cr = false
      text.each_char do |c|
        case c
        when Char::REPLACEMENT  then nil
        when '\n'               then chars << '\n' unless prev_cr
        when '\r'               then chars << '\n'
        when '\t'               then 4.times { chars << ' ' }
        when '\u200C', '\u200D' then chars << c
        when .control?          then nil
        else                         chars << c
        end
        prev_cr = c == '\r'
      end
      chars
    end

    private def change_char(i : Int32, & : Char -> Char) : Nil
      line = @value[@row].dup
      line[i] = yield line[i]
      @value[@row] = line
    end

    private def transpose_left : Nil
      line = @value[@row]
      return if @col == 0 || line.size < 2
      self.cursor_column = @col - 1 if @col >= line.size
      @value[@row] = line = line.dup.swap(@col - 1, @col)
      self.cursor_column = @col + 1 if @col < line.size
    end

    private def delete_word_left : Nil
      line = @value[@row]
      return if @col == 0 || line.empty?
      old_col = @col
      self.cursor_column = @col - 1
      while line[@col].whitespace?
        break if @col <= 0
        self.cursor_column = @col - 1
      end
      while @col > 0
        if line[@col].whitespace?
          self.cursor_column = @col + 1 if @col > 0
          break
        end
        self.cursor_column = @col - 1
      end
      @value[@row] = old_col > line.size ? line[0, @col] : line[0, @col] + line[old_col..]
    end

    private def delete_word_right : Nil
      line = @value[@row]
      return if @col >= line.size || line.empty?
      old_col = @col
      while @col < line.size && line[@col].whitespace?
        self.cursor_column = @col + 1
      end
      while @col < line.size && !line[@col].whitespace?
        self.cursor_column = @col + 1
      end
      @value[@row] = line[0, old_col] + line[@col..]
      self.cursor_column = old_col
    end

    private def character_right : Nil
      if @col < @value[@row].size
        self.cursor_column = UnicodeUtil::Cells.cluster_after(@value[@row], @col)
      elsif @row < @value.size - 1
        @row += 1
        self.cursor_column = 0
      end
    end

    private def character_left(inside_line : Bool) : Nil
      if @col == 0 && @row != 0
        @row -= 1
        self.cursor_column = @value[@row].size
        return unless inside_line
      end
      self.cursor_column = UnicodeUtil::Cells.cluster_before(@value[@row], @col) if @col > 0
    end

    private def word_left : Nil
      loop do
        character_left(true)
        break if @col < @value[@row].size && !@value[@row][@col].whitespace?
        break if @row == 0 && @col == 0
      end
      while @col > 0
        break if @value[@row][@col - 1].whitespace?
        self.cursor_column = @col - 1
      end
    end

    private def word_right(& : Int32, Int32 ->) : Nil
      while @col >= @value[@row].size || @value[@row][@col].whitespace?
        break if @row == @value.size - 1 && @col == @value[@row].size
        character_right
      end
      n = 0
      while @col < @value[@row].size
        break if @value[@row][@col].whitespace?
        yield n, @col
        self.cursor_column = @col + 1
        n += 1
      end
    end

    private def merge_line_below(row : Int32) : Nil
      return if row >= @value.size - 1
      @value[row] = @value[row] + @value.delete_at(row + 1)
    end

    private def merge_line_above(row : Int32) : Nil
      return if row <= 0
      @col = @value[row - 1].size
      @row -= 1
      @value[row - 1] = @value[row - 1] + @value.delete_at(row)
    end

    private def split_line(row : Int32, col : Int32) : Nil
      line = @value[row]
      @value[row] = line[0, col]
      @value.insert(row + 1, line[col..])
      @col = 0
      @row += 1
    end

    private def line_info : LineInfo
      grid = wrapped(@value[@row])
      counter = 0
      grid.each_with_index do |line, i|
        if counter + line.size == @col && i + 1 < grid.size
          return LineInfo.new(height: grid.size, row_offset: i + 1, start_column: @col,
            width: grid[i + 1].size, char_width: UnicodeUtil::Cells.of(line.join))
        end
        if counter + line.size >= @col
          return LineInfo.new(char_offset: UnicodeUtil::Cells.of(line[0, Math.max(0, @col - counter)].join),
            column_offset: @col - counter, height: grid.size, row_offset: i, start_column: counter,
            width: line.size, char_width: UnicodeUtil::Cells.of(line.join))
        end
        counter += line.size
      end
      LineInfo.new
    end

    private def cursor_line_relative(delta : Int32) : Nil
      return if delta == 0
      li = line_info
      char_offset = Math.max(@last_char_offset, li.char_offset)
      @last_char_offset = char_offset
      if delta > 0
        delta.times do
          if li.row_offset + 1 >= li.height && @row < @value.size - 1
            @row += 1
            @col = 0
          else
            @col = Math.min(li.start_column + li.width + 2, @value[@row].size - 1)
          end
          li = line_info
        end
      else
        (-delta).times do
          if li.row_offset <= 0 && @row > 0
            @row -= 1
            @col = @value[@row].size
          else
            @col = li.start_column - 2
          end
          li = line_info
        end
      end
      nli = line_info
      @col = nli.start_column
      if nli.width <= 0
        reposition_view
        return
      end
      offset = 0
      while offset < char_offset
        break if @row >= @value.size || @col >= @value[@row].size || offset >= nli.char_width - 1
        offset += UnicodeUtil::Cells.of(@value[@row][@col].to_s)
        @col += 1
      end
      reposition_view
    end

    private def page_up : Nil
      offset = @y_offset - cursor_line_number
      offset < 0 ? cursor_line_relative(offset) : cursor_line_relative(-@height)
    end

    private def page_down : Nil
      offset = cursor_line_number - @y_offset
      offset < @height - 1 ? cursor_line_relative(@height - 1 - offset) : cursor_line_relative(@height)
    end

    private def cursor_line_number : Int32
      (0...@row).sum { |i| wrapped(@value[i]).size } + line_info.row_offset
    end

    private def reposition_view : Nil
      top = @y_offset
      bottom = top + @height - 1
      row = cursor_line_number
      if row < top
        scroll_to(top - (top - row))
      elsif row > bottom
        scroll_to(top + (row - bottom))
      end
    end

    # Scrolls sideways so the cursor is in view, with wrapping off.
    private def follow_x : Nil
      if @soft_wrap
        @x_offset = 0
        return
      end
      at = UnicodeUtil::Cells.of(@value[@row][0, @col].join)
      @x_offset = at if at < @x_offset
      @x_offset = at - @width + 1 if at >= @x_offset + @width
    end

    private def scroll_to(offset : Int32) : Nil
      @y_offset = offset.clamp(0, Math.max(0, @vp_lines.size - @height))
    end

    private def set_content(text : String) : Nil
      @vp_lines = text.split('\n')
      @vp_lines.clear if @vp_lines.size == 1 && Ansi.width(@vp_lines[0]) == 0
      max_offset = Math.max(0, @vp_lines.size - @height)
      @y_offset = max_offset if @y_offset > max_offset
    end

    private def viewport_view : String
      return "" if @vp_width == 0 || @height == 0
      top = Math.min(@y_offset, @vp_lines.size)
      lines = @vp_lines[top, Math.min(@height, @vp_lines.size - top)]
      if !@soft_wrap
        lead = @vp_width - @width
        lines = lines.map { |l| Ansi.cut(l, 0, lead) + Ansi.cut(l, lead + @x_offset, lead + @x_offset + @width) }
      elsif lines.any? { |l| Ansi.width(l) > @vp_width }
        lines = lines.map { |l| Ansi.cut(l, 0, @vp_width) }
      end
      Style.new.width(@vp_width).height(@height).render(lines.join('\n'))
    end

    private def prompt_view : String
      @styles.computed_prompt.render(@prompt)
    end

    # The prompt's place on a row past the end of the text.
    private def past_end_view : String
      @prompt_past_end ? prompt_view : " " * UnicodeUtil::Cells.of(@prompt)
    end

    private def line_number_view(n : Int32, cursor_line : Bool) : String
      return "" unless @show_line_numbers
      str = n <= 0 ? " " : n.to_s
      text_style = cursor_line ? @styles.computed_cursor_line : @styles.computed_text
      number_style = cursor_line ? @styles.computed_cursor_line_number : @styles.computed_line_number
      text_style.render(number_style.render(" #{str.rjust(@max_height.to_s.size)} "))
    end

    private def render_content : String
      @cursor.text_style = @styles.computed_cursor_line
      info = line_info
      String.build do |s|
        @value.each_with_index do |line, l|
          style = @row == l ? @styles.computed_cursor_line : @styles.computed_text
          start = 0
          span = line_selection(l)
          wrapped(line).each_with_index do |wrapped_line, wl|
            s << style.render(prompt_view)
            s << line_number_view(wl == 0 ? l + 1 : -1, @row == l) if @show_line_numbers
            text = wrapped_line.join
            str_width = UnicodeUtil::Cells.of(text)
            padding = @width - str_width
            if str_width > @width && @soft_wrap
              text = text.rchop(' ')
              padding = 0
            end
            chars = text.chars
            if @row == l && info.row_offset == wl
              paint(s, style, chars[0, info.column_offset], start, span)
              if @col >= line.size && info.char_offset >= @width
                @cursor.char = " "
                s << @cursor.view
              else
                @cursor.char = chars[info.column_offset]?.try(&.to_s) || " "
                s << style.render(@cursor.view)
                paint(s, style, chars[(info.column_offset + 1)..]? || [] of Char, start + info.column_offset + 1, span)
              end
            else
              paint(s, style, chars, start, span)
            end
            start += wrapped_line.size
            s << style.render(" " * Math.max(0, padding))
            s << '\n'
          end
        end
        @height.times do
          s << past_end_view
          gutter = @end_of_buffer_character.to_s
          s << @styles.computed_end_of_buffer.render(gutter + " " * Math.max(0, @width - UnicodeUtil::Cells.of(gutter)))
          s << '\n'
        end
      end
    end

    # Returns the characters of line *l* the selection covers, as a range, or nil.
    private def line_selection(l : Int32) : Range(Int32, Int32)?
      r0, c0, r1, c1 = selection || return nil
      return nil unless r0 <= l <= r1
      (l == r0 ? c0 : 0)...(l == r1 ? c1 : Int32::MAX)
    end

    # Writes *chars*, which start at character *from* of their line, in *style*, and the ones in *span* in the
    # selection style.
    private def paint(io : IO, style : Style, chars : Array(Char), from : Int32, span : Range(Int32, Int32)?) : Nil
      return if chars.empty?
      unless span
        io << style.render(chars.join)
        return
      end
      a = (span.begin - from).clamp(0, chars.size)
      b = span.end == Int32::MAX ? chars.size : (span.end - from).clamp(0, chars.size)
      io << style.render(chars[0, a].join) if a > 0
      io << @styles.selection.render(chars[a...b].join) if b > a
      io << style.render(chars[b..].join) if b < chars.size
    end

    private def placeholder_view : String
      text = Ansi.hardwrap(Ansi.wrap(@placeholder, @width), @width, true)
      plines = text.strip.split('\n')
      content = String.build do |s|
        @height.times do |i|
          has_line = plines.size > i
          line_style = has_line ? @styles.computed_cursor_line : @styles.computed_placeholder
          s << line_style.render(has_line ? prompt_view : past_end_view)
          if @show_line_numbers
            if i == 0
              s << line_number_view(1, has_line)
            elsif has_line
              s << line_number_view(0, has_line)
            end
          end
          if i == 0
            @cursor.text_style = @styles.computed_placeholder
            first = plines[0]
            ch = ""
            UnicodeUtil::Cells.each_cluster(first) do |offset, size, _|
              ch = first.byte_slice(offset, size)
              break
            end
            @cursor.char = ch
            s << line_style.render(@cursor.view)
            s << line_style.render(@styles.computed_placeholder.render(first.byte_slice(ch.bytesize)))
            s << line_style.render(" " * Math.max(0, @width - Ansi.width(first)))
          elsif has_line
            s << line_style.render(plines[i] + " " * Math.max(0, @width - UnicodeUtil::Cells.of(plines[i])))
          else
            s << @styles.computed_end_of_buffer.render(@end_of_buffer_character.to_s)
          end
          s << '\n'
        end
      end
      set_content(content)
      @styles.base.render(viewport_view)
    end

    private def wrapped(line : Array(Char)) : Array(Array(Char))
      return [line] unless @soft_wrap
      @wrap_cache[line] ||= begin
        # Lines edited away stay behind; twice the text leaves room for them.
        @wrap_cache.clear if @wrap_cache.size > Math.max(1000, @value.size * 2)
        TextArea.wrap(line, @width)
      end
    end

    private def digits(n : Int32) : Int32
      n == 0 ? 1 : n.abs.to_s.size
    end

    # Soft-wraps *chars* at word boundaries to *width* cells; every line keeps its trailing spaces.
    def self.wrap(chars : Array(Char), width : Int32) : Array(Array(Char))
      lines = [[] of Char]
      word = [] of Char
      spaces = 0
      chars.each do |c|
        if c.whitespace?
          spaces += 1
        else
          word << c
        end
        if spaces > 0
          if cells(lines.last) + cells(word) + spaces > width
            lines << word + [' '] * spaces
          else
            lines.last.concat(word).concat([' '] * spaces)
          end
          spaces = 0
          word = [] of Char
        elsif cells(word) + UnicodeUtil::Cells.of(word.last.to_s) > width
          lines << [] of Char unless lines.last.empty?
          lines.last.concat(word)
          word = [] of Char
        end
      end
      if cells(lines.last) + cells(word) + spaces >= width
        lines << word + [' '] * (spaces + 1)
      else
        lines.last.concat(word).concat([' '] * (spaces + 1))
      end
      lines
    end

    private def self.cells(chars : Array(Char)) : Int32
      UnicodeUtil::Cells.of(chars.join)
    end
  end
end
