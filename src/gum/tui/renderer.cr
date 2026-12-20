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
      return if view == @last_frame
      @last_frame = view
      cols, rows = Term.size(@io) || {0, 0}
      lines = @profile.convert(view).split('\n')
      lines = lines.map { |l| Ansi.truncate(l, cols) } if cols > 0
      if rows > 0 && lines.size > rows
        # The alternate screen clips the frame at the bottom; inline frames drop lines from the top.
        lines = @alt_screen ? lines[0, rows] : lines[(lines.size - rows)..]
      end
      frame = String.build do |buf|
        rewind(buf)
        lines.each_with_index do |line, i|
          buf << "\r\n" if i > 0
          buf << CLEAR_LINE << line
        end
        buf << CLEAR_BELOW if lines.size < @lines.size
      end
      @lines = lines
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
            rewind(io)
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

    private def rewind(io : IO) : Nil
      io << '\r'
      io << "\e[" << (@lines.size - 1) << 'A' if @lines.size > 1
    end
  end
end
