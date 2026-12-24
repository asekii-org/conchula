module Conchula::TUI
  # A key press: a named key or a character, with modifiers.
  #
  # `#to_s` gives the name key bindings match on, as in Bubble Tea:
  # the typed text for plain characters (`"a"`, `"G"`), otherwise the
  # keystroke (`"ctrl+c"`, `"alt+b"`, `"shift+tab"`, `"space"`).
  struct Key
    # The key's base name: a lowercase character or a name like `up` or `enter`.
    getter code : String

    # The text the key types; empty for named and modified keys.
    getter text : String

    getter? ctrl : Bool
    getter? alt : Bool
    getter? shift : Bool

    def initialize(@code : String, @text : String = "", *, @ctrl = false, @alt = false, @shift = false)
    end

    # Returns the key for the typed character *c*.
    def self.char(c : Char) : Key
      return new("space", " ") if c == ' '
      lower = c.downcase
      new(lower.to_s, c.to_s, shift: lower != c)
    end

    # Returns the modifiers and base name joined, as in `ctrl+shift+up`.
    def keystroke : String
      String.build do |io|
        io << "ctrl+" if @ctrl
        io << "alt+" if @alt
        io << "shift+" if @shift && @text.empty?
        io << @code
      end
    end

    def to_s(io : IO) : Nil
      if !@text.empty? && @text != " "
        io << @text
      else
        io << keystroke
      end
    end

    # Returns whether this key's name is one of *names*.
    def matches?(*names : String) : Bool
      s = to_s
      names.any? { |n| n == s }
    end

    # :ditto:
    def matches?(names : Enumerable(String)) : Bool
      s = to_s
      names.any? { |n| n == s }
    end

    # Returns the typed character when the key types exactly one, else nil.
    def char? : Char?
      return nil if @ctrl || @alt || @text.empty?
      @text.size == 1 ? @text[0] : nil
    end
  end

  # Turns terminal input bytes into key and paste messages.
  class InputParser
    PASTE_START = "\e[200~"
    PASTE_END   = "\e[201~"

    CSI_FINALS = {
      'A' => "up", 'B' => "down", 'C' => "right", 'D' => "left",
      'H' => "home", 'F' => "end", 'E' => "begin",
      'P' => "f1", 'Q' => "f2", 'R' => "f3", 'S' => "f4",
    }

    TILDE_CODES = {
      1 => "home", 2 => "insert", 3 => "delete", 4 => "end", 5 => "pgup", 6 => "pgdown",
      7 => "home", 8 => "end", 11 => "f1", 12 => "f2", 13 => "f3", 14 => "f4", 15 => "f5",
      17 => "f6", 18 => "f7", 19 => "f8", 20 => "f9", 21 => "f10", 23 => "f11", 24 => "f12",
    }

    @pending = Bytes.empty
    @paste : String::Builder? = nil

    # Whether the next `ESC[row;colR` answers a cursor query. Otherwise it is F3 with modifiers, which some
    # terminals send in the same form.
    # :nodoc:
    property? expect_cursor : Bool = false

    # Returns the messages *bytes* complete, keeping an unfinished sequence for the next call.
    #
    # With *flush*, an unfinished sequence is read as typed (a lone ESC is the esc key).
    def feed(bytes : Bytes, flush : Bool = true) : Array(Msg)
      buf = @pending.empty? ? bytes : (@pending + bytes)
      @pending = Bytes.empty
      msgs = [] of Msg
      i = 0
      while i < buf.size
        if paste = @paste
          rest = String.new(buf[i..])
          if idx = rest.index(PASTE_END)
            paste << rest[0, idx]
            msgs << PasteMsg.new(paste.to_s)
            @paste = nil
            i += rest[0, idx].bytesize + PASTE_END.bytesize
          else
            paste << rest
            i = buf.size
          end
          next
        end
        consumed = parse_one(buf, i, msgs, flush)
        if consumed == 0
          @pending = buf[i..].dup
          break
        end
        i += consumed
      end
      msgs
    end

    # Returns the bytes one event at *i* takes (0 when incomplete), appending its message to *msgs*.
    private def parse_one(buf : Bytes, i : Int32, msgs : Array(Msg), flush : Bool) : Int32
      b = buf[i]
      if b == 0x1b
        return parse_escape(buf, i, msgs, flush)
      end
      if b < 0x20 || b == 0x7f
        msgs << KeyMsg.new(control_key(b))
        return 1
      end
      len = utf8_length(b)
      if i + len > buf.size
        return 0 unless flush
        len = buf.size - i
      end
      String.new(buf[i, len]).each_char do |c|
        msgs << KeyMsg.new(Key.char(c))
      end
      len
    end

    private def utf8_length(b : UInt8) : Int32
      case b
      when 0xc0..0xdf then 2
      when 0xe0..0xef then 3
      when 0xf0..0xf7 then 4
      else                 1
      end
    end

    private def control_key(b : UInt8, alt : Bool = false) : Key
      case b
      when 0x00 then Key.new("@", ctrl: true, alt: alt)
      when 0x09 then Key.new("tab", alt: alt)
      when 0x0d then Key.new("enter", alt: alt)
      when 0x1b then Key.new("esc", alt: alt)
      when 0x7f then Key.new("backspace", alt: alt)
      when 0x01..0x1a
        Key.new((b + 0x60).chr.to_s, ctrl: true, alt: alt)
      else
        Key.new(((b & 0x1f) + 0x40).chr.to_s, ctrl: true, alt: alt)
      end
    end

    private def parse_escape(buf : Bytes, i : Int32, msgs : Array(Msg), flush : Bool) : Int32
      if i + 1 >= buf.size
        return 0 unless flush
        msgs << KeyMsg.new(Key.new("esc"))
        return 1
      end
      nxt = buf[i + 1]
      case nxt
      when '['.ord
        parse_csi(buf, i, msgs, flush)
      when 'O'.ord
        if i + 2 >= buf.size
          return 0 unless flush
          msgs << KeyMsg.new(Key.new("o", alt: true))
          return 2
        end
        if name = CSI_FINALS[buf[i + 2].chr]?
          msgs << KeyMsg.new(Key.new(name))
        end
        3
      when 0x1b
        msgs << KeyMsg.new(Key.new("esc"))
        1
      else
        if nxt < 0x20 || nxt == 0x7f
          msgs << KeyMsg.new(control_key(nxt, alt: true))
          return 2
        end
        len = utf8_length(nxt)
        return 0 if i + 1 + len > buf.size && !flush
        len = Math.min(len, buf.size - i - 1)
        c = String.new(buf[i + 1, len])[0]
        code = c == ' ' ? "space" : c.downcase.to_s
        msgs << KeyMsg.new(Key.new(code, alt: true, shift: c.uppercase?))
        1 + len
      end
    end

    # Decodes an SGR mouse report, `ESC [ < code ; x ; y M` (`m` on release), or returns nil for motion without a
    # button held.
    private def mouse(params : String, release : Bool) : MouseMsg?
      code, x, y = params[1..].split(';').map(&.to_i?)
      return nil unless code && x && y
      motion = code & 32 != 0
      return nil if motion && (code & 64 != 0 || code & 3 == 3)
      button = if code & 64 != 0
                 {MouseMsg::Button::WheelUp, MouseMsg::Button::WheelDown,
                  MouseMsg::Button::WheelLeft, MouseMsg::Button::WheelRight}[code & 3]
               else
                 {MouseMsg::Button::Left, MouseMsg::Button::Middle, MouseMsg::Button::Right, MouseMsg::Button::None}[code & 3]
               end
      MouseMsg.new(button, x - 1, y - 1, release: release, shift: code & 4 != 0, alt: code & 8 != 0, ctrl: code & 16 != 0,
        motion: motion)
    rescue IndexError
      nil
    end

    private def parse_csi(buf : Bytes, i : Int32, msgs : Array(Msg), flush : Bool) : Int32
      j = i + 2
      while j < buf.size && (0x20..0x3f).includes?(buf[j])
        j += 1
      end
      if j >= buf.size
        return 0 unless flush
        return buf.size - i
      end
      final = buf[j].chr
      params = String.new(buf[(i + 2)...j])
      len = j - i + 1

      if final == '~' && params == "200"
        @paste = String::Builder.new
        return len
      end
      if params.starts_with?('<') && final.in?('M', 'm')
        mouse(params, final == 'm').try { |m| msgs << m }
        return len
      end
      return len if params.starts_with?('<') || params.starts_with?('?') || params.starts_with?('>')

      if final == 'R' && @expect_cursor && (row = params.partition(';')[0].to_i?)
        @expect_cursor = false
        msgs << CursorMsg.new(row - 1)
        return len
      end

      parts = params.split(';')
      mods = (parts[1]?.try(&.split(':').first.to_i?) || 1) - 1
      shift = mods & 1 != 0
      alt = mods & 2 != 0
      ctrl = mods & 4 != 0

      name = case final
             when '~'
               TILDE_CODES[parts[0].to_i? || 0]?
             when 'Z'
               shift = true
               "tab"
             else
               CSI_FINALS[final]?
             end
      msgs << KeyMsg.new(Key.new(name, ctrl: ctrl, alt: alt, shift: shift)) if name
      len
    end
  end
end
