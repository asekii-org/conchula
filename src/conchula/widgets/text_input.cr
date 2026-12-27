require "base64"

module Conchula::Widgets
  # A single-line text field with Emacs-style editing keys.
  class TextInput
    enum EchoMode
      Normal
      Password
      None
    end

    CHARACTER_FORWARD         = Binding.new(%w(right ctrl+f))
    CHARACTER_BACKWARD        = Binding.new(%w(left ctrl+b))
    WORD_FORWARD              = Binding.new(%w(alt+right ctrl+right alt+f))
    WORD_BACKWARD             = Binding.new(%w(alt+left ctrl+left alt+b))
    DELETE_WORD_BACKWARD      = Binding.new(%w(alt+backspace ctrl+backspace ctrl+w))
    DELETE_WORD_FORWARD       = Binding.new(%w(alt+delete ctrl+delete alt+d))
    DELETE_AFTER_CURSOR       = Binding.new(%w(ctrl+k))
    DELETE_BEFORE_CURSOR      = Binding.new(%w(ctrl+u))
    DELETE_CHARACTER_BACKWARD = Binding.new(%w(backspace ctrl+h))
    DELETE_CHARACTER_FORWARD  = Binding.new(%w(delete ctrl+d))
    LINE_START                = Binding.new(%w(home ctrl+a))
    LINE_END                  = Binding.new(%w(end ctrl+e))
    PASTE                     = Binding.new(%w(ctrl+v))
    SUGGESTION_KEYS           = Binding.new(%w(tab down ctrl+n up ctrl+p))

    # Text pasted from the clipboard with ctrl+v.
    class ClipboardMsg < TUI::Msg
      getter text : String

      def initialize(@text : String)
      end
    end

    property prompt : String = "> "
    property placeholder : String = ""
    property prompt_style : Style = Style.new
    property placeholder_style : Style = Style.new.foreground("240")
    property text_style : Style = Style.new
    property echo_mode : EchoMode = EchoMode::Normal
    property echo_character : Char = '*'
    # The maximum number of characters; 0 means no limit.
    property char_limit : Int32 = 0
    getter width : Int32 = 0
    getter cursor : Cursor
    getter pos : Int32 = 0

    @value = [] of Char
    @offset = 0
    @offset_right = 0
    @focus = false

    def initialize(@cursor : Cursor = Cursor.new)
    end

    def value : String
      @value.join
    end

    # Replaces the value with *text*, with tabs and newlines turned into spaces.
    def value=(text : String) : Nil
      chars = sanitize(text)
      empty = @value.empty?
      @value = @char_limit > 0 && chars.size > @char_limit ? chars[0, @char_limit] : chars
      self.pos = @value.size if (@pos == 0 && empty) || @pos > @value.size
      handle_overflow
    end

    def width=(w : Int32) : Nil
      @width = w
      handle_overflow
    end

    def pos=(p : Int32) : Nil
      @pos = p.clamp(0, @value.size)
      handle_overflow
    end

    # Moves the cursor to the character at cell *column* of the view and focuses the field.
    def move_to(column : Int32) : TUI::Cmd?
      unless @echo_mode.none?
        cell = column - Ansi.width(@prompt_style.render(@prompt))
        index = @offset
        UnicodeUtil::Cells.each_cluster(@value[@offset...@offset_right]) do |_, size, width|
          break if cell < width
          cell -= width
          index += size
        end
        self.pos = index
      end
      @focus ? @cursor.reset_blink : focus
    end

    def focus : TUI::Cmd?
      @focus = true
      @cursor.focus
    end

    def blur : Nil
      @focus = false
      @cursor.blur
    end

    def focused? : Bool
      @focus
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      return nil unless @focus
      old_pos = @pos
      case msg
      when TUI::KeyMsg
        case msg
        when DELETE_WORD_BACKWARD then delete_word_backward
        when DELETE_CHARACTER_BACKWARD
          if @pos > 0
            from = Clusters.before(@value, @pos)
            @value = @value[0, from] + @value[@pos..]
            self.pos = from
          end
        when WORD_BACKWARD then word_backward
        when CHARACTER_BACKWARD
          self.pos = Clusters.before(@value, @pos) if @pos > 0
        when WORD_FORWARD then word_forward
        when CHARACTER_FORWARD
          self.pos = Clusters.after(@value, @pos) if @pos < @value.size
        when LINE_START then self.pos = 0
        when DELETE_CHARACTER_FORWARD
          @value = @value[0, @pos] + @value[Clusters.after(@value, @pos)..] if @pos < @value.size
        when LINE_END             then self.pos = @value.size
        when DELETE_AFTER_CURSOR  then delete_after_cursor
        when DELETE_BEFORE_CURSOR then delete_before_cursor
        when PASTE                then return Clipboard.paste_cmd
        when DELETE_WORD_FORWARD  then delete_word_forward
        when SUGGESTION_KEYS
        else
          insert(msg.key.text) unless msg.key.ctrl? || msg.key.alt? || msg.key.super?
        end
      when TUI::PasteMsg then insert(msg.text)
      when ClipboardMsg  then insert(msg.text)
      end
      cmd = @cursor.update(msg)
      cmd = TUI.batch(cmd, @cursor.reset_blink) if old_pos != @pos
      handle_overflow
      cmd
    end

    def view : String
      return placeholder_view if @value.empty? && !@placeholder.empty?
      text = @text_style.inline
      value = @value[@offset...@offset_right]
      pos = Math.max(0, @pos - @offset)
      v = text.render(echo(value[0, pos].join))
      if pos < value.size
        @cursor.text_style = @text_style
        @cursor.char = echo(value[pos].to_s)
        v += @cursor.view
        v += text.render(echo(value[(pos + 1)..].join))
      else
        @cursor.text_style = @text_style
        @cursor.char = " "
        v += @cursor.view
      end
      val_width = UnicodeUtil::Cells.of(value.join)
      if @width > 0 && val_width <= @width
        padding = Math.max(0, @width - val_width)
        padding += 1 if val_width + padding <= @width && pos < value.size
        v += text.render(" " * padding)
      end
      @prompt_style.render(@prompt) + v
    end

    private def placeholder_view : String
      first, rest = @placeholder[0]? || ' ', @placeholder.lchop
      @cursor.text_style = @placeholder_style
      @cursor.char = first.to_s
      v = @cursor.view
      return @prompt_style.render(@prompt) + v if @width < 1

      avail = @width + 1 - UnicodeUtil::Cells.of(first.to_s)
      shown = String.build do |io|
        rest.each_char do |char|
          cells = UnicodeUtil::Cells.of(char.to_s)
          break if cells > avail
          avail -= cells
          io << char
        end
      end
      v += @placeholder_style.render(shown)
      v += @placeholder_style.render(" " * Math.max(0, avail))
      @prompt_style.render(@prompt) + v
    end

    private def echo(s : String) : String
      case @echo_mode
      in .password? then @echo_character.to_s * UnicodeUtil::Cells.of(s)
      in .none?     then ""
      in .normal?   then s
      end
    end

    private def sanitize(text : String) : Array(Char)
      chars = [] of Char
      text.each_char do |c|
        case c
        when Char::REPLACEMENT  then next
        when '\r', '\n', '\t'   then chars << ' '
        when '\u200C', '\u200D' then chars << c
        when .control?          then next
        else                         chars << c
        end
      end
      chars
    end

    private def insert(text : String) : Nil
      paste = sanitize(text)
      if @char_limit > 0
        avail = @char_limit - @value.size
        return if avail <= 0
        paste = paste[0, avail] if avail < paste.size
      end
      text = (@value[0, @pos] + paste + @value[@pos..]).join
      @pos += paste.size
      self.value = text
    end

    private def handle_overflow : Nil
      if @width <= 0 || UnicodeUtil::Cells.of(@value.join) <= @width
        @offset = 0
        @offset_right = @value.size
        return
      end
      @offset_right = Math.min(@offset_right, @value.size)
      if @pos < @offset
        @offset = @pos
        w = 0
        i = 0
        runes = @value[@offset..]
        while i < runes.size && w <= @width
          w += UnicodeUtil::Cells.of(runes[i].to_s)
          i += 1 if w <= @width + 1
        end
        @offset_right = @offset + i
      elsif @pos >= @offset_right
        @offset_right = @pos
        w = 0
        runes = @value[0, @offset_right]
        i = runes.size - 1
        while i > 0 && w < @width
          w += UnicodeUtil::Cells.of(runes[i].to_s)
          i -= 1 if w <= @width
        end
        @offset = @offset_right - (runes.size - 1 - i)
      end
    end

    private def delete_before_cursor : Nil
      @value = @value[@pos..]
      @offset = 0
      self.pos = 0
    end

    private def delete_after_cursor : Nil
      @value = @value[0, @pos]
      self.pos = @value.size
    end

    private def delete_word_backward : Nil
      return if @pos == 0 || @value.empty?
      return delete_before_cursor unless @echo_mode.normal?
      old = @pos
      self.pos = @pos - 1
      while @value[@pos].whitespace?
        break if @pos <= 0
        self.pos = @pos - 1
      end
      while @pos > 0
        if !@value[@pos].whitespace?
          self.pos = @pos - 1
        else
          self.pos = @pos + 1 if @pos > 0
          break
        end
      end
      @value = old > @value.size ? @value[0, @pos] : @value[0, @pos] + @value[old..]
    end

    private def delete_word_forward : Nil
      return if @pos >= @value.size || @value.empty?
      return delete_after_cursor unless @echo_mode.normal?
      old = @pos
      self.pos = @pos + 1
      while @pos < @value.size && @value[@pos].whitespace?
        self.pos = @pos + 1
      end
      while @pos < @value.size && !@value[@pos].whitespace?
        self.pos = @pos + 1
      end
      @value = @value[0, old] + @value[@pos..]
      self.pos = old
    end

    private def word_backward : Nil
      return if @pos == 0 || @value.empty?
      return self.pos = 0 unless @echo_mode.normal?
      i = @pos - 1
      while i >= 0 && @value[i].whitespace?
        self.pos = @pos - 1
        i -= 1
      end
      while i >= 0 && !@value[i].whitespace?
        self.pos = @pos - 1
        i -= 1
      end
    end

    private def word_forward : Nil
      return if @pos >= @value.size || @value.empty?
      return self.pos = @value.size unless @echo_mode.normal?
      i = @pos
      while i < @value.size && @value[i].whitespace?
        self.pos = @pos + 1
        i += 1
      end
      while i < @value.size && !@value[i].whitespace?
        self.pos = @pos + 1
        i += 1
      end
    end
  end

  # Reads and writes the system clipboard through the platform's clipboard tool.
  module Clipboard
    WRITE_COMMANDS = [
      {"wl-copy", [] of String},
      {"xclip", ["-in", "-selection", "clipboard"]},
      {"xsel", ["--input", "--clipboard"]},
      {"pbcopy", [] of String},
    ]

    COMMANDS = [
      {"wl-paste", ["--no-newline"]},
      {"xclip", ["-out", "-selection", "clipboard"]},
      {"xsel", ["--output", "--clipboard"]},
      {"pbpaste", [] of String},
    ]

    # Clipboard tools run in command fibers; one at a time keeps a paste from reading before an earlier copy
    # or cut lands.
    @@lock = Mutex.new

    # Returns the clipboard text, or nil when no clipboard tool works.
    def self.read : String?
      @@lock.synchronize do
        COMMANDS.each do |cmd, args|
          next unless Process.find_executable(cmd)
          out_io = IO::Memory.new
          status = Process.run(cmd, args, output: out_io, error: Process::Redirect::Close)
          return out_io.to_s if status.success?
        end
        nil
      end
    end

    # Puts *text* on the clipboard and returns whether a clipboard tool took it.
    def self.write(text : String) : Bool
      @@lock.synchronize do
        WRITE_COMMANDS.each do |cmd, args|
          next unless Process.find_executable(cmd)
          status = Process.run(cmd, args, input: IO::Memory.new(text), output: Process::Redirect::Close,
            error: Process::Redirect::Close)
          return true if status.success?
        end
        false
      end
    end

    # Puts *text* on the clipboard with a clipboard tool, else asks the terminal to with OSC 52.
    def self.copy(text : String) : Nil
      return if write(text)
      # The terminal itself, which is not stderr when conchula runs in a session's pane.
      File.open("/dev/tty", "w", &.print(osc52(text))) rescue nil
    end

    # Returns a command that puts *text* on the clipboard; see `.copy`.
    def self.copy_cmd(text : String) : TUI::Cmd
      -> { copy(text); nil.as(TUI::Msg?) }
    end

    # Returns a command that sends the clipboard's text as a `TextInput::ClipboardMsg`; see `.read`.
    def self.paste_cmd : TUI::Cmd
      -> { read.try { |text| TextInput::ClipboardMsg.new(text).as(TUI::Msg?) } }
    end

    # Returns the OSC 52 sequence that asks the terminal to put *text* on the clipboard, for when no clipboard
    # tool runs, as over SSH.
    def self.osc52(text : String) : String
      "\e]52;c;#{Base64.strict_encode(text)}\a"
    end
  end
end
