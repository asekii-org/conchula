require "termutil/terminal/terminal"
require "termutil/pty/pty"

module Gum::Widgets
  # A terminal in a pane: runs a program on a pseudo-terminal and shows its screen, sending it the keys, pastes and
  # mouse reports the pane gets.
  #
  # The model quits when the program ends; `#status` then holds how it ended.
  class Terminal < TUI::Model
    # Output of the program of terminal *id*.
    class OutputMsg < TUI::Msg
      getter id : Int32
      getter bytes : Bytes

      def initialize(@id : Int32, @bytes : Bytes)
      end
    end

    # The end of the program of terminal *id*.
    class ExitMsg < TUI::Msg
      getter id : Int32
      getter status : Process::Status

      def initialize(@id : Int32, @status : Process::Status)
      end
    end

    # gum's names of keys without text, and the terminal keys they are.
    KEYS = {
      "up" => TermUtil::Key::Up, "down" => TermUtil::Key::Down, "left" => TermUtil::Key::Left,
      "right" => TermUtil::Key::Right, "home" => TermUtil::Key::Home, "end" => TermUtil::Key::End,
      "begin" => TermUtil::Key::KPBegin, "insert" => TermUtil::Key::Insert, "delete" => TermUtil::Key::Delete,
      "pgup" => TermUtil::Key::PageUp, "pgdown" => TermUtil::Key::PageDown,
      "backspace" => TermUtil::Key::Backspace, "enter" => TermUtil::Key::Return, "tab" => TermUtil::Key::Tab,
      "esc" => TermUtil::Key::Escape,
      "f1" => TermUtil::Key::F1, "f2" => TermUtil::Key::F2, "f3" => TermUtil::Key::F3, "f4" => TermUtil::Key::F4,
      "f5" => TermUtil::Key::F5, "f6" => TermUtil::Key::F6, "f7" => TermUtil::Key::F7, "f8" => TermUtil::Key::F8,
      "f9" => TermUtil::Key::F9, "f10" => TermUtil::Key::F10, "f11" => TermUtil::Key::F11,
      "f12" => TermUtil::Key::F12,
    }

    # gum's names of keys that stand for a character.
    CHARS = {"space" => ' '}

    # The mouse buttons programs know, by the number they report.
    BUTTONS = {
      TUI::MouseMsg::Button::Left => 1, TUI::MouseMsg::Button::Middle => 2, TUI::MouseMsg::Button::Right => 3,
    }

    # SGR parameters of the cell flags.
    ATTRS = {
      TermUtil::Attr::Bold => "1", TermUtil::Attr::Faint => "2", TermUtil::Attr::Italic => "3",
      TermUtil::Attr::Underline => "4", TermUtil::Attr::Blink => "5", TermUtil::Attr::Reverse => "7",
      TermUtil::Attr::Invisible => "8", TermUtil::Attr::Struck => "9",
    }

    # Rows the wheel scrolls the history by.
    WHEEL_ROWS = 3

    @@ids = 0

    getter id : Int32
    getter argv : Array(String)
    getter term : TermUtil::Terminal
    getter process : Process
    # How the program ended, once it has.
    getter status : Process::Status? = nil
    # Rows the view is scrolled back into the history.
    getter scroll = 0
    # The name `#title` falls back to, in place of the command.
    property label : String? = nil
    @pty : Term::Pty
    @focused = true
    @buffer = Bytes.new(65_536)

    # Starts *argv* on a terminal of *cols* by *rows* cells, keeping *history* rows that scroll off, with *env*
    # added to the command's environment.
    #
    # Raises `Gum::Error` when *argv*'s program cannot be started.
    def initialize(@argv : Array(String), cols : Int32 = 80, rows : Int32 = 24, *, history : Int32 = 10_000,
                   env : Hash(String, String)? = nil)
      @id = @@ids += 1
      cols = Math.max(cols, 1)
      rows = Math.max(rows, 1)
      @term = TermUtil::Terminal.new(cols, rows, TermUtil::Terminal::Options.new(history: history))
      @pty = Term::Pty.new(cols, rows)
      @process = begin
        @pty.spawn(@argv, env)
      rescue e
        @pty.close
        raise e
      end
      @pty.release
    end

    # Returns the window title the program set, else the `#label` or the command.
    def title : String
      @term.title.presence || @label || @argv.join(' ')
    end

    # Returns the text of the history and the main screen, blank lines at the end dropped.
    def text : String
      lines = (-@term.history_size...@term.rows).map { |y| @term.row_text(y) }
      while lines.last?.try(&.empty?)
        lines.pop
      end
      lines.join('\n')
    end

    def exited? : Bool
      !@status.nil?
    end

    def init : TUI::Cmd?
      read
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      case msg
      when OutputMsg
        return nil unless msg.id == @id
        @term.feed(msg.bytes)
        answer
        read
      when ExitMsg
        return nil unless msg.id == @id
        @status = msg.status
        @pty.close
        TUI::QUIT
      when TUI::ResizeMsg
        resize(msg.width, msg.height)
        nil
      when TUI::KeyMsg
        key(msg.key)
        nil
      when TUI::PasteMsg
        return nil if exited?
        @scroll = 0
        @term.paste(msg.text)
        answer
        nil
      when TUI::MouseMsg
        mouse(msg)
        nil
      end
    end

    def focused=(value : Bool) : Nil
      @focused = value
      @term.focus(value)
      answer
    end

    # Sends *signal* to the program's foreground job.
    def signal(signal : Signal) : Nil
      @pty.signal(signal) || Term.signal_group(@process, signal)
    end

    # Ends the program, hanging up its terminal as closing a terminal window does.
    def close : Nil
      signal(Signal::HUP) unless exited?
      @pty.close
    end

    # Returns the terminal key event for *key*, or nil when there is none.
    def self.event(key : TUI::Key) : TermUtil::KeyEvent?
      mods = TermUtil::Mods::None
      mods |= TermUtil::Mods::Control if key.ctrl?
      mods |= TermUtil::Mods::Alt if key.alt?
      unless key.text.empty?
        text = key.text
        return TermUtil::KeyEvent.new(code: text[0].ord.to_u32, mods: mods, text: text)
      end
      if named = KEYS[key.code]?
        mods |= TermUtil::Mods::Shift if key.shift?
        return TermUtil::KeyEvent.new(key: named, mods: mods)
      end
      char = CHARS[key.code]? || (key.code.size == 1 ? key.code[0] : return nil)
      char = char.upcase if key.shift?
      TermUtil::KeyEvent.new(code: char.ord.to_u32, mods: mods)
    end

    # Returns the program's screen as lines of styled text, scrolled back by `#scroll` rows, with the cursor
    # reversed while the pane has focus.
    def view : String
      cols = @term.cols
      cx, cy = @term.cursor
      cursor = @focused && @scroll == 0 && @term.cursor_visible?
      String.build do |io|
        @term.rows.times do |y|
          io << '\n' if y > 0
          row = y - @scroll
          last = ""
          x = 0
          while x < cols
            cell = @term.cell(x, row)
            if cell.attr.wdummy?
              x += 1
              next
            end
            sgr = Terminal.sgr(cell, cursor && x == cx && y == cy)
            if sgr != last
              io << "\e[0" << sgr << 'm'
              last = sgr
            end
            if cell.rune == 0 && cell.cluster.nil?
              io << ' '
            else
              cell.to_s(io)
            end
            x += 1
          end
          io << "\e[0m" unless last.empty?
        end
      end
    end

    # Returns the SGR parameters after a reset that draw *cell*, reversed when it is the *cursor*; each starts
    # with `;`.
    def self.sgr(cell : TermUtil::Cell, cursor : Bool = false) : String
      attr = cell.attr
      return cursor ? ";7" : "" if attr.none? && cell.fg == TermUtil::Palette::FOREGROUND &&
                                   cell.bg == TermUtil::Palette::BACKGROUND
      String.build do |io|
        ATTRS.each do |flag, param|
          on = attr.includes?(flag)
          on = !on if flag.reverse? && cursor
          io << ';' << param if on
        end
        color(io, cell.fg, 30, 90, 38, TermUtil::Palette::FOREGROUND)
        color(io, cell.bg, 40, 100, 48, TermUtil::Palette::BACKGROUND)
      end
    end

    private def self.color(io : IO, c : UInt32, base : Int32, bright : Int32, extended : Int32, default : UInt32) : Nil
      return if c == default
      if TermUtil::TrueColor.true?(c)
        io << ';' << extended << ";2;" << ((c >> 16) & 0xff) << ';' << ((c >> 8) & 0xff) << ';' << (c & 0xff)
      elsif c < 8
        io << ';' << base + c
      elsif c < 16
        io << ';' << bright + c - 8
      elsif c < 256
        io << ';' << extended << ";5;" << c
      end
    end

    private def read : TUI::Cmd
      id = @id
      pty = @pty
      buffer = @buffer
      process = @process
      ->{
        n = pty.read(buffer)
        (n > 0 ? OutputMsg.new(id, buffer[0, n].dup) : ExitMsg.new(id, process.wait)).as(TUI::Msg?)
      }
    end

    # Writes the replies, keys and reports the terminal has for the program.
    private def answer : Nil
      return unless @term.output?
      bytes = @term.take_output
      @pty.write(bytes) unless exited?
    end

    private def resize(width : Int32, height : Int32) : Nil
      width = Math.max(width, 1)
      height = Math.max(height, 1)
      return if width == @term.cols && height == @term.rows
      @term.resize(width, height)
      @pty.resize(width, height) unless exited?
      @scroll = @scroll.clamp(0, @term.history_size)
      answer
    end

    private def key(key : TUI::Key) : Nil
      return if exited?
      event = Terminal.event(key) || return
      @scroll = 0
      @term.key(event)
      answer
    end

    private def mouse(msg : TUI::MouseMsg) : Nil
      mods = TermUtil::Mods::None
      mods |= TermUtil::Mods::Shift if msg.shift?
      mods |= TermUtil::Mods::Alt if msg.alt?
      mods |= TermUtil::Mods::Control if msg.ctrl?
      if @term.mouse_tracking? && !exited? && @scroll == 0
        if msg.wheel?
          dy = msg.button.wheel_up? ? -1.0 : msg.button.wheel_down? ? 1.0 : 0.0
          dx = msg.button.wheel_left? ? -1.0 : msg.button.wheel_right? ? 1.0 : 0.0
          @term.mouse_scroll(msg.x, msg.y, dx, dy, mods)
        else
          action = msg.release? ? TermUtil::Terminal::MouseAction::Release : msg.motion? ? TermUtil::Terminal::MouseAction::Motion : TermUtil::Terminal::MouseAction::Press
          @term.mouse(action, BUTTONS[msg.button]? || 0, msg.x, msg.y, mods, held: msg.motion?)
        end
        answer
        return
      end
      if msg.button.wheel_up?
        @scroll = Math.min(@scroll + WHEEL_ROWS, @term.history_size)
      elsif msg.button.wheel_down?
        @scroll = Math.max(@scroll - WHEEL_ROWS, 0)
      end
    end
  end
end
