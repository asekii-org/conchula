require "vtutil"

module Conchula::Widgets
  # A terminal in a pane: runs a program on a pseudo-terminal and shows its screen, sending it the keys, pastes and
  # mouse reports the pane gets.
  #
  # The model quits when the program ends; `#status` then holds how it ended.
  #
  # The mouse selects text unless the program reads it, or with alt held: a drag selects characters, a double click
  # words and a triple click lines, and letting go copies the selection to the clipboard. The wheel scrolls the
  # history.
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

    # conchula's names of keys without text, and the terminal keys they are.
    KEYS = {
      "up" => VTUtil::Key::Up, "down" => VTUtil::Key::Down, "left" => VTUtil::Key::Left,
      "right" => VTUtil::Key::Right, "home" => VTUtil::Key::Home, "end" => VTUtil::Key::End,
      "begin" => VTUtil::Key::KPBegin, "insert" => VTUtil::Key::Insert, "delete" => VTUtil::Key::Delete,
      "pgup" => VTUtil::Key::PageUp, "pgdown" => VTUtil::Key::PageDown,
      "backspace" => VTUtil::Key::Backspace, "enter" => VTUtil::Key::Return, "tab" => VTUtil::Key::Tab,
      "esc" => VTUtil::Key::Escape,
      "f1" => VTUtil::Key::F1, "f2" => VTUtil::Key::F2, "f3" => VTUtil::Key::F3, "f4" => VTUtil::Key::F4,
      "f5" => VTUtil::Key::F5, "f6" => VTUtil::Key::F6, "f7" => VTUtil::Key::F7, "f8" => VTUtil::Key::F8,
      "f9" => VTUtil::Key::F9, "f10" => VTUtil::Key::F10, "f11" => VTUtil::Key::F11,
      "f12" => VTUtil::Key::F12, "f13" => VTUtil::Key::F13, "f14" => VTUtil::Key::F14,
      "f15" => VTUtil::Key::F15, "f16" => VTUtil::Key::F16, "f17" => VTUtil::Key::F17,
      "f18" => VTUtil::Key::F18, "f19" => VTUtil::Key::F19, "f20" => VTUtil::Key::F20,
      "menu" => VTUtil::Key::Menu,
    }

    # conchula's names of keys that stand for a character.
    CHARS = {"space" => ' '}

    # The mouse buttons programs know, by the number they report.
    BUTTONS = {
      TUI::MouseMsg::Button::Left => 1, TUI::MouseMsg::Button::Middle => 2, TUI::MouseMsg::Button::Right => 3,
    }

    # A cell without styles: `Cell.new` alone has palette color 0 for both colors.
    PLAIN = VTUtil::Cell.new(fg: VTUtil::Palette::FOREGROUND, bg: VTUtil::Palette::BACKGROUND)

    # SGR parameters of the cell flags; `.style` writes the underline, which has shapes.
    ATTRS = {
      {VTUtil::Attr::Bold, 1}, {VTUtil::Attr::Faint, 2}, {VTUtil::Attr::Italic, 3},
      {VTUtil::Attr::Blink, 5}, {VTUtil::Attr::Reverse, 7}, {VTUtil::Attr::Invisible, 8},
      {VTUtil::Attr::Struck, 9},
    }

    # Rows the wheel scrolls the history by.
    WHEEL_ROWS = 3

    # What a first, second and third click in a row select.
    CLICK_KINDS = [VTUtil::Terminal::SelectionKind::Chars, VTUtil::Terminal::SelectionKind::Words,
                   VTUtil::Terminal::SelectionKind::Lines]

    @@ids = 0

    getter id : Int32
    getter argv : Array(String)
    getter term : VTUtil::Terminal
    getter emulator : VTUtil::Emulator
    getter process : Process
    # How the program ended, once it has.
    getter status : Process::Status? = nil
    # The name `#title` falls back to, in place of the command.
    property label : String? = nil
    @pty : Term::Pty
    @focused = true
    @buffer = Bytes.new(65_536)
    # Whether a press started a selection the button still holds, and whether it has grown past one cell.
    @selecting = false
    @dragged = false
    @presses = TUI::ClickCounter.new
    @edge = TUI::EdgeScroll.new

    # Starts *argv* on a terminal of *cols* by *rows* cells, keeping *history* rows that scroll off, with *env*
    # added to the command's environment.
    #
    # Raises `Conchula::Error` when *argv*'s program cannot be started.
    def self.new(argv : Array(String), cols : Int32 = 80, rows : Int32 = 24, *, history : Int32 = 10_000,
                 env : Hash(String, String)? = nil) : self
      pty = Term::Pty.new(cols, rows)
      hosted = Env.hosted
      env = env ? hosted.merge(env) : hosted if hosted
      new(argv, pty, pty.spawn(argv, env), cols, rows, history: history, reads: true)
    end

    # Takes over *process*, started as *argv* and running on *pty*, on a terminal of *cols* by *rows* cells that
    # shows *seed*, the output so far.
    #
    # Unless *reads* is set, the first `OutputMsg` for `#id` must come from whoever read *pty* until now; the
    # terminal reads from then on.
    def initialize(@argv : Array(String), @pty : Term::Pty, @process : Process, cols : Int32, rows : Int32, *,
                   seed : Bytes = Bytes.empty, history : Int32 = 10_000, @reads : Bool = false)
      @id = @@ids += 1
      cols = Math.max(cols, 1)
      rows = Math.max(rows, 1)
      @term = VTUtil::Terminal.new(cols, rows, VTUtil::Terminal::Options.new(history: history))
      # Glyphs a program registers would need a view that draws them.
      @emulator = VTUtil::Emulator.new(@term, VTUtil::Emulator::Options.new(name: "conchula", version: VERSION, glyphs: false))
      @emulator.focused = @focused
      @pty.resize(cols, rows)
      return if seed.empty?
      @emulator.feed(seed)
      answer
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

    # Returns the rows the view is scrolled back into the history.
    def scroll : Int32
      @term.view_offset
    end

    # Returns the selected text, or nil when nothing is selected.
    def selected : String?
      @term.selected_text.presence
    end

    def init : TUI::Cmd?
      read if @reads
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      case msg
      when OutputMsg
        return nil unless msg.id == @id
        @emulator.feed(msg.bytes)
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
        @term.scroll_to_bottom
        @emulator.paste(msg.text)
        answer
        nil
      when TUI::MouseMsg
        mouse(msg)
      when TUI::EdgeScroll::TickMsg
        @edge.update(msg) do |rows|
          @term.scroll_view(-rows)
          extend_to(@edge.x, @edge.y)
        end
      end
    end

    def focused=(value : Bool) : Nil
      @focused = value
      @edge.stop unless value
      @emulator.focused = value
      answer
    end

    # Sends *signal* to the program's foreground job.
    def signal(signal : Signal) : Nil
      @pty.signal(signal, @process)
    end

    # Ends the program, hanging up its terminal as closing a terminal window does.
    def close : Nil
      signal(Signal::HUP) unless exited?
      @pty.close
    end

    # Returns the terminal key event for *key*, or nil when there is none.
    def self.event(key : TUI::Key) : VTUtil::KeyEvent?
      mods = VTUtil::Mods::None
      mods |= VTUtil::Mods::Control if key.ctrl?
      mods |= VTUtil::Mods::Alt if key.alt?
      mods |= VTUtil::Mods::Super if key.super?
      unless key.text.empty?
        text = key.text
        return VTUtil::KeyEvent.new(code: text[0].ord.to_u32, mods: mods, text: text)
      end
      if named = KEYS[key.code]?
        mods |= VTUtil::Mods::Shift if key.shift?
        return VTUtil::KeyEvent.new(key: named, mods: mods)
      end
      char = CHARS[key.code]? || (key.code.size == 1 ? key.code[0] : return nil)
      shifted = char
      if key.shift?
        mods |= VTUtil::Mods::Shift
        shifted = char.upcase
      end
      # The text goes after ESC for alt; with ctrl the code picks the control byte.
      text = key.ctrl? ? "" : shifted.to_s
      VTUtil::KeyEvent.new(code: char.ord.to_u32, shifted: shifted.ord.to_u32, mods: mods, text: text)
    end

    # Returns the program's screen as lines of styled text, scrolled back by `#scroll` rows, with the selection
    # and, while the pane has focus, the cursor reversed.
    def view : String
      cx, cy = @term.cursor
      offset = @term.view_offset
      cursor = @focused && offset == 0 && @term.cursor_visible?
      selection = @term.selection?
      String.build(@term.cols * @term.rows) do |io|
        @term.rows.times do |y|
          io << '\n' if y > 0
          span = selection ? @term.selection_span(@term.view_ref(y)) : nil
          row(io, y - offset, cursor && y == cy ? cx : nil, span)
        end
      end
    end

    def pointer_shape(x : Int32, y : Int32) : VTUtil::PointerShape
      own = @emulator.mouse_tracking? && !exited? && !@selecting && @term.view_offset == 0
      @term.pointer_shape || (own ? VTUtil::PointerShape::Default : VTUtil::PointerShape::Text)
    end

    # Writes row *y* to *io*, reversing the cell at column *cursor* and the cells of *span*.
    private def row(io : IO, y : Int32, cursor : Int32?, span : {Int32, Int32}?) : Nil
      last = PLAIN
      last_invert = false
      link = nil.as(VTUtil::Link?)
      @term.cols.times do |x|
        cell = @term.cell(x, y)
        next if cell.attr.wdummy?
        invert = x == cursor
        invert = !invert if span && span[0] <= x <= span[1]
        unless invert == last_invert && Terminal.same_style?(cell, last)
          Terminal.style(io, cell, invert)
          last = cell
          last_invert = invert
        end
        unless cell.link == link
          link = cell.link
          Terminal.link(io, link)
        end
        if cell.rune == 0 && cell.cluster.nil?
          io << ' '
        else
          cell.to_s(io)
        end
      end
      Terminal.link(io, nil) if link
      io << "\e[0m" unless !last_invert && Terminal.same_style?(last, PLAIN)
    end

    # :nodoc:
    def self.same_style?(a : VTUtil::Cell, b : VTUtil::Cell) : Bool
      a.fg == b.fg && a.bg == b.bg && a.ul_color == b.ul_color && a.overline == b.overline &&
        a.underline == b.underline && ATTRS.all? { |flag, _| a.attr.includes?(flag) == b.attr.includes?(flag) }
    end

    # Writes the sequence that draws *cell* to *io*, whatever style came before, with its colors swapped when
    # *invert* is set, as for the cursor and the selection.
    def self.style(io : IO, cell : VTUtil::Cell, invert : Bool = false) : Nil
      io << "\e[0"
      ATTRS.each do |flag, param|
        on = cell.attr.includes?(flag)
        on = !on if flag.reverse? && invert
        io << ';' << param if on
      end
      underline = cell.underline
      if underline.single?
        io << ";4"
      elsif !underline.none?
        io << ";4:" << underline.value
      end
      io << ";53" if cell.overline
      color(io, cell.fg, 30, 90, 38, VTUtil::Palette::FOREGROUND)
      color(io, cell.bg, 40, 100, 48, VTUtil::Palette::BACKGROUND)
      underline_color(io, cell.ul_color)
      io << 'm'
    end

    # Writes the sequence that starts *link* to *io*, or ends the open one when it is nil.
    def self.link(io : IO, link : VTUtil::Link?) : Nil
      io << "\e]8;"
      if link
        io << "id=" << link.id unless link.id.empty?
        io << ';' << link.uri
      else
        io << ';'
      end
      io << '\a'
    end

    # Underline colors have no short forms: `58` takes a palette index or a true color. They are joined with
    # colons, so a terminal that does not know 58 skips the color as a whole.
    private def self.underline_color(io : IO, c : UInt32) : Nil
      if VTUtil::TrueColor.true?(c)
        io << ";58:2::" << ((c >> 16) & 0xff) << ':' << ((c >> 8) & 0xff) << ':' << (c & 0xff)
      elsif c < 256
        io << ";58:5:" << c
      end
    end

    private def self.color(io : IO, c : UInt32, base : Int32, bright : Int32, extended : Int32, default : UInt32) : Nil
      return if c == default
      if VTUtil::TrueColor.true?(c)
        io << ';' << extended << ";2;" << ((c >> 16) & 0xff) << ';' << ((c >> 8) & 0xff) << ';' << (c & 0xff)
      elsif c < 8
        io << ';' << base + c
      elsif c < 16
        io << ';' << bright + c - 8
      elsif c < 256
        io << ';' << extended << ";5;" << c
      end
    end

    # Waits for the program to end and returns how it did.
    def wait : Process::Status
      @pty.wait
    end

    private def read : TUI::Cmd
      id = @id
      pty = @pty
      buffer = @buffer
      -> {
        n = pty.read(buffer)
        (n > 0 ? OutputMsg.new(id, buffer[0, n].dup) : ExitMsg.new(id, pty.wait)).as(TUI::Msg?)
      }
    end

    # Writes the replies, keys and reports the terminal has for the program.
    private def answer : Nil
      return unless @emulator.output?
      bytes = @emulator.take_output
      @pty.write(bytes) unless exited?
    end

    private def resize(width : Int32, height : Int32) : Nil
      width = Math.max(width, 1)
      height = Math.max(height, 1)
      return if width == @term.cols && height == @term.rows
      @term.resize(width, height)
      @pty.resize(width, height) unless exited?
      answer
    end

    private def key(key : TUI::Key) : Nil
      return if exited?
      event = Terminal.event(key) || return
      @term.clear_selection
      @term.scroll_to_bottom
      @emulator.key(event)
      answer
    end

    private def mouse(msg : TUI::MouseMsg) : TUI::Cmd?
      mods = VTUtil::Mods::None
      mods |= VTUtil::Mods::Shift if msg.shift?
      mods |= VTUtil::Mods::Alt if msg.alt?
      mods |= VTUtil::Mods::Control if msg.ctrl?
      if @emulator.mouse_tracking? && !exited? && !msg.alt? && !@selecting && @term.view_offset == 0
        if msg.wheel?
          dy = msg.button.wheel_up? ? -1.0 : msg.button.wheel_down? ? 1.0 : 0.0
          dx = msg.button.wheel_left? ? -1.0 : msg.button.wheel_right? ? 1.0 : 0.0
          @emulator.mouse_scroll(msg.x, msg.y, dx, dy, mods)
        else
          action = msg.release? ? VTUtil::Emulator::MouseAction::Release : msg.motion? ? VTUtil::Emulator::MouseAction::Motion : VTUtil::Emulator::MouseAction::Press
          @emulator.mouse(action, BUTTONS[msg.button]? || 0, msg.x, msg.y, mods, held: msg.motion? && !msg.button.none?)
        end
        answer
        return nil
      end
      if msg.wheel?
        lines = msg.wheel_lines
        @term.scroll_view(-lines * WHEEL_ROWS) unless lines == 0
        extend_to(msg.x, msg.y) if @selecting
        return nil
      end
      drag(msg)
    end

    # Starts, grows or ends a selection with the left button, and copies it when the button goes up.
    private def drag(msg : TUI::MouseMsg) : TUI::Cmd?
      if msg.release?
        return nil unless @selecting
        @selecting = false
        @edge.stop
        unless @dragged
          @term.clear_selection
          return nil
        end
        text = selected || return nil
        return Widgets::Clipboard.copy_cmd(text)
      end
      if msg.motion?
        return nil unless @selecting
        extend_to(msg.x, msg.y)
        @dragged = true
        # Holding the drag past an edge scrolls the history that way.
        return @edge.drag(msg, @term.rows + @edge.margin)
      end
      return nil unless msg.button.left?
      x = msg.x.clamp(0, @term.cols - 1)
      y = msg.y.clamp(0, @term.rows - 1)
      clicks = @presses.press(x, y)
      @term.select(x, y, CLICK_KINDS[clicks - 1])
      @selecting = true
      @dragged = clicks > 1
      @edge.stop
      # The view may touch the top of the screen, where the pointer can't go past it. A drag that starts in the first
      # row stays there without scrolling.
      @edge.margin = y == 0 ? 0 : 1
      nil
    end

    private def extend_to(x : Int32, y : Int32) : Nil
      @term.extend_selection(x.clamp(0, @term.cols - 1), y.clamp(0, @term.rows - 1))
    end
  end
end
