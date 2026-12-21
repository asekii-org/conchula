module Gum::TUI
  # Draws frames inline below the cursor, repainting the previous frame in place.
  class Renderer
    HIDE_CURSOR   = "\e[?25l"
    SHOW_CURSOR   = "\e[?25h"
    PASTE_ON      = "\e[?2004h"
    PASTE_OFF     = "\e[?2004l"
    ALT_SCREEN    = "\e[?1049h"
    MAIN_SCREEN   = "\e[?1049l"
    CLEAR_LINE    = "\e[2K"
    CLEAR_BELOW   = "\e[J"
    CURSOR_HOME   = "\e[H"

    @lines = [] of String
    @last_frame : String? = nil
    # The width the previous frame was drawn at, 0 when unknown.
    @cols = 0

    def initialize(@io : IO::FileDescriptor, *, @alt_screen : Bool = false)
      @profile = Ansi::Profile.detect(@io, ENV.to_h)
    end

    # Hides the cursor and turns on bracketed paste (and the alternate screen when asked).
    def start : Nil
      @io << ALT_SCREEN << CURSOR_HOME if @alt_screen
      @io << HIDE_CURSOR << PASTE_ON
      @io.flush
    end

    # Draws *view*, replacing the previous frame.
    def render(view : String) : Nil
      cols, rows = Term.size(@io) || {0, 0}
      return if view == @last_frame && cols == @cols
      @last_frame = view
      lines = @profile.convert(view).split('\n')
      lines = lines.map { |l| Ansi.truncate(l, cols) } if cols > 0
      # Terminals drop blank cells when they reflow, so padding would make rewinding count rows that are gone.
      lines = lines.map { |l| Renderer.trim(l) }
      if rows > 0 && lines.size > rows
        # The alternate screen clips the frame at the bottom; inline frames drop lines from the top.
        lines = @alt_screen ? lines[0, rows] : lines[(lines.size - rows)..]
      end
      frame = String.build do |buf|
        rewind(buf, cols)
        lines.each_with_index do |line, i|
          buf << "\r\n" if i > 0
          buf << CLEAR_LINE << line
        end
        buf << CLEAR_BELOW if lines.size < Renderer.rows(@lines, @cols, cols)
      end
      @lines = lines
      @cols = cols
      @io << frame
      @io.flush
    end

    # Draws the last frame *view*, restores the cursor and leaves the cursor below the output.
    def stop(view : String) : Nil
      if @alt_screen
        @io << MAIN_SCREEN
      else
        @last_frame = nil
        if view.empty?
          clear = String.build do |io|
            rewind(io, Term.size(@io).try(&.[0]) || 0)
            io << CLEAR_LINE << CLEAR_BELOW
          end
          @io << clear
        else
          render(view)
          @io << "\r\n"
        end
      end
      @io << PASTE_OFF << SHOW_CURSOR
      @io.flush
      @lines.clear
    end

    # Moves the cursor to the start of the previous frame, now that the terminal is *cols* wide.
    private def rewind(io : IO, cols : Int32) : Nil
      io << '\r'
      up = Renderer.rows(@lines, @cols, cols) - 1
      io << "\e[" << up << 'A' if up > 0
    end

    # Returns the rows *lines* drawn *was* columns wide take once the terminal is *now* wide. Terminals that
    # reflow (most do) wrap lines wider than a narrower window onto more rows.
    def self.rows(lines : Array(String), was : Int32, now : Int32) : Int32
      return lines.size unless 0 < now < was
      lines.sum { |line| Math.max(1, (Ansi.width(line) + now - 1) // now) }
    end

    # Returns *line* without the spaces at its end that are drawn in no style; clearing the line already blanks
    # them. Spaces in a style, as a coloured background, stay.
    def self.trim(line : String) : String
      return line unless line.ends_with?(' ') || line.ends_with?('m')
      # Byte offset after the last cell that must stay, and whether no style is active.
      keep = 0
      plain = true
      reader = Char::Reader.new(line)
      while reader.has_next?
        char = reader.current_char
        if char == '\e'
          start = reader.pos
          reader.next_char
          if reader.current_char == '['
            reader.next_char
            while reader.has_next? && !reader.current_char.in?('@'..'~')
              reader.next_char
            end
            if reader.current_char == 'm'
              params = line.byte_slice(start + 2, reader.pos - start - 2)
              plain = params.empty? || params == "0"
            end
          end
          reader.next_char if reader.has_next?
          next
        end
        reader.next_char
        keep = reader.pos unless char == ' ' && plain
      end
      return line if keep == line.bytesize
      # Drop the unstyled spaces but keep the escape sequences among and after them.
      String.build do |io|
        io << line.byte_slice(0, keep)
        line.byte_slice(keep).scan(/\e(?:\[[0-?]*[ -\/]*[@-~]|.)/) { |m| io << m[0] }
      end
    end
  end
end
