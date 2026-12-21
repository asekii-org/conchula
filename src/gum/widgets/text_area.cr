module Gum::Widgets
  # A multi-line text editor with soft wrapping, line numbers and a scrolling view.
  class TextArea
    MIN_HEIGHT        =     1
    DEFAULT_MAX_WIDTH =   500
    MAX_LINES         = 10000

    CHARACTER_FORWARD     = Binding.new(%w(right ctrl+f))
    CHARACTER_BACKWARD    = Binding.new(%w(left ctrl+b))
    WORD_FORWARD          = Binding.new(%w(alt+right alt+f))
    WORD_BACKWARD         = Binding.new(%w(alt+left alt+b))
    LINE_NEXT             = Binding.new(%w(down ctrl+n))
    LINE_PREVIOUS         = Binding.new(%w(up ctrl+p))
    DELETE_WORD_BACKWARD  = Binding.new(%w(alt+backspace ctrl+w))
    DELETE_WORD_FORWARD   = Binding.new(%w(alt+delete alt+d))
    DELETE_AFTER_CURSOR   = Binding.new(%w(ctrl+k))
    DELETE_BEFORE_CURSOR  = Binding.new(%w(ctrl+u))
    DELETE_CHAR_BACKWARD  = Binding.new(%w(backspace ctrl+h))
    DELETE_CHAR_FORWARD   = Binding.new(%w(delete ctrl+d))
    LINE_START            = Binding.new(%w(home ctrl+a))
    LINE_END              = Binding.new(%w(end ctrl+e))
    PAGE_UP               = Binding.new(%w(pgup))
    PAGE_DOWN             = Binding.new(%w(pgdown))
    PASTE                 = Binding.new(%w(ctrl+v))
    INPUT_BEGIN           = Binding.new(%w(alt+< ctrl+home))
    INPUT_END             = Binding.new(%w(alt+> ctrl+end))
    CAPITALIZE_WORD       = Binding.new(%w(alt+c))
    LOWERCASE_WORD        = Binding.new(%w(alt+l))
    UPPERCASE_WORD        = Binding.new(%w(alt+u))
    TRANSPOSE_BACKWARD    = Binding.new(%w(ctrl+t))

    # Styles of the parts of the editor; the `computed_*` styles inherit `base`.
    record Styles,
      base : Style = Style.new,
      text : Style = Style.new,
      line_number : Style = Style.new.foreground("7"),
      cursor_line_number : Style = Style.new.foreground("240"),
      cursor_line : Style = Style.new.background("0"),
      end_of_buffer : Style = Style.new.foreground("0"),
      placeholder : Style = Style.new.foreground("240"),
      prompt : Style = Style.new.foreground("7") do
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
    property placeholder : String = ""
    property? show_line_numbers : Bool = true
    property end_of_buffer_character : Char = ' '
    property char_limit : Int32 = 0
    property max_height : Int32 = 99
    property max_width : Int32 = DEFAULT_MAX_WIDTH
    property styles : Styles = Styles.new
    property insert_newline : Binding = Binding.new(%w(enter ctrl+m))
    getter cursor : Cursor
    getter width : Int32 = 0
    getter height : Int32 = 0
    getter row : Int32 = 0
    getter col : Int32 = 0
    getter? focused : Bool = false
    # Whether long lines wrap; when they do not, the view scrolls sideways to the cursor.
    getter? soft_wrap : Bool = true
    @x_offset = 0

    @value : Array(Array(Char)) = [[] of Char]
    @last_char_offset = 0
    @y_offset = 0
    @vp_width = 0
    @vp_lines = [] of String
    @wrap_cache = {} of {String, Int32} => Array(Array(Char))

    def initialize(@cursor : Cursor = Cursor.new)
      self.height = 6
      self.width = 40
    end

    # Returns the text, lines joined with newlines.
    def value : String
      @value.map(&.join).join('\n')
    end

    # Replaces the text with *text* and moves the cursor to its end.
    def value=(text : String) : Nil
      reset
      insert(text)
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

    # Returns the number of cells the text takes, newlines counting one each.
    def length : Int32
      @value.sum { |r| UnicodeWidth.of(r.join) } + @value.size - 1
    end

    def focus : TUI::Cmd?
      @focused = true
      @cursor.focus
    end

    def blur : Nil
      @focused = false
      @cursor.blur
    end

    def reset : Nil
      @value = [[] of Char]
      @row = 0
      @y_offset = 0
      self.cursor_column = 0
    end

    # Sets the total width: the prompt, line numbers and frame of `Styles#base` take their share first.
    def width=(w : Int32) : Nil
      prompt_width = UnicodeWidth.of(@prompt)
      outer = @styles.base.horizontal_frame_size
      inner = prompt_width
      inner += digits(@max_height) + 2 if @show_line_numbers
      input_width = Math.max(w, inner + outer + 1)
      input_width = Math.min(input_width, @max_width) if @max_width > 0
      @vp_width = input_width - outer
      @width = input_width - outer - inner
    end

    def height=(h : Int32) : Nil
      @height = @max_height > 0 ? h.clamp(MIN_HEIGHT, @max_height) : Math.max(h, MIN_HEIGHT)
      # A taller area shows the lines above it held back.
      @y_offset = Math.min(@y_offset, Math.max(0, rows - @height))
      reposition_view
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
      when TUI::PasteMsg
        insert(msg.text)
      when TextInput::ClipboardMsg
        insert(msg.text)
      when TUI::KeyMsg
        cmd = handle_key(msg)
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

    private def handle_key(msg : TUI::KeyMsg) : TUI::Cmd?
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
          line.delete_at(@col - 1)
          self.cursor_column = @col - 1
        end
      when DELETE_CHAR_FORWARD
        line.delete_at(@col) if !line.empty? && @col < line.size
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
      when LINE_END           then self.cursor_column = line.size
      when LINE_START         then self.cursor_column = 0
      when CHARACTER_FORWARD  then character_right
      when LINE_NEXT          then cursor_line_relative(1)
      when WORD_FORWARD       then word_right { }
      when PASTE              then return ->{ Clipboard.read.try { |t| TextInput::ClipboardMsg.new(t).as(TUI::Msg?) } }
      when CHARACTER_BACKWARD then character_left(false)
      when LINE_PREVIOUS      then cursor_line_relative(-1)
      when WORD_BACKWARD      then word_left
      when INPUT_BEGIN
        @row = 0
        self.cursor_column = 0
        reposition_view
      when INPUT_END
        @row = @value.size - 1
        self.cursor_column = @value[@row].size
        reposition_view
      when PAGE_UP        then page_up
      when PAGE_DOWN      then page_down
      when LOWERCASE_WORD then word_right { |_, i| @value[@row][i] = @value[@row][i].downcase }
      when UPPERCASE_WORD then word_right { |_, i| @value[@row][i] = @value[@row][i].upcase }
      when CAPITALIZE_WORD
        word_right { |n, i| @value[@row][i] = @value[@row][i].titlecase if n == 0 }
      when TRANSPOSE_BACKWARD then transpose_left
      else
        insert(msg.key.text)
      end
      nil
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
        when Char::REPLACEMENT then nil
        when '\n'              then chars << '\n' unless prev_cr
        when '\r'              then chars << '\n'
        when '\t'              then 4.times { chars << ' ' }
        when .control?         then nil
        else                        chars << c
        end
        prev_cr = c == '\r'
      end
      chars
    end

    private def transpose_left : Nil
      line = @value[@row]
      return if @col == 0 || line.size < 2
      self.cursor_column = @col - 1 if @col >= line.size
      line.swap(@col - 1, @col)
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
        self.cursor_column = @col + 1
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
      self.cursor_column = @col - 1 if @col > 0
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
            width: grid[i + 1].size, char_width: UnicodeWidth.of(line.join))
        end
        if counter + line.size >= @col
          return LineInfo.new(char_offset: UnicodeWidth.of(line[0, Math.max(0, @col - counter)].join),
            column_offset: @col - counter, height: grid.size, row_offset: i, start_column: counter,
            width: line.size, char_width: UnicodeWidth.of(line.join))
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
        offset += UnicodeWidth.of(@value[@row][@col].to_s)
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
      at = UnicodeWidth.of(@value[@row][0, @col].join)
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
          wrapped(line).each_with_index do |wrapped_line, wl|
            s << style.render(prompt_view)
            s << line_number_view(wl == 0 ? l + 1 : -1, @row == l) if @show_line_numbers
            text = wrapped_line.join
            str_width = UnicodeWidth.of(text)
            padding = @width - str_width
            if str_width > @width && @soft_wrap
              text = text.rchop(' ')
              padding = 0
            end
            chars = text.chars
            if @row == l && info.row_offset == wl
              s << style.render(chars[0, info.column_offset].join)
              if @col >= line.size && info.char_offset >= @width
                @cursor.char = " "
                s << @cursor.view
              else
                @cursor.char = chars[info.column_offset]?.try(&.to_s) || " "
                s << style.render(@cursor.view)
                s << style.render(chars[(info.column_offset + 1)..]?.try(&.join) || "")
              end
            else
              s << style.render(text)
            end
            s << style.render(" " * Math.max(0, padding))
            s << '\n'
          end
        end
        @height.times do
          s << prompt_view
          gutter = @end_of_buffer_character.to_s
          s << @styles.computed_end_of_buffer.render(gutter + " " * Math.max(0, @width - UnicodeWidth.of(gutter)))
          s << '\n'
        end
      end
    end

    private def placeholder_view : String
      text = Ansi.hardwrap(Ansi.wrap(@placeholder, @width), @width, true)
      plines = text.strip.split('\n')
      content = String.build do |s|
        @height.times do |i|
          has_line = plines.size > i
          line_style = has_line ? @styles.computed_cursor_line : @styles.computed_placeholder
          s << line_style.render(prompt_view)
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
            UnicodeWidth.each_cluster(first) do |offset, size, _|
              ch = first.byte_slice(offset, size)
              break
            end
            @cursor.char = ch
            s << line_style.render(@cursor.view)
            s << line_style.render(@styles.computed_placeholder.render(first.byte_slice(ch.bytesize)))
            s << line_style.render(" " * Math.max(0, @width - Ansi.width(first)))
          elsif has_line
            s << line_style.render(plines[i] + " " * Math.max(0, @width - UnicodeWidth.of(plines[i])))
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
      key = {line.join, @width}
      @wrap_cache[key] ||= begin
        @wrap_cache.clear if @wrap_cache.size > 1000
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
        elsif cells(word) + UnicodeWidth.of(word.last.to_s) > width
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
      UnicodeWidth.of(chars.join)
    end
  end
end
