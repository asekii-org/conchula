module Conchula::Commands::Shell
  # Output as lines a pager can show: colours kept, other terminal controls dropped, a carriage return starting
  # its line over, and only the last *limit* lines kept.
  class Scrollback
    # A terminal control sequence: CSI, OSC, a character set choice or a two-byte escape.
    SEQUENCE = /\e(?:\[[0-9;:?<>=]*[ -\/]*[@-~]|\][^\a\e]*(?:\a|\e\\)|[()][0-9A-Za-z]|[^\[\]()])/

    getter lines = [] of String
    getter partial = ""
    @pending = ""
    @return = false

    def initialize(@limit : Int32 = 10_000)
    end

    # Adds *chunk*, which may end inside a control sequence.
    def <<(chunk : String) : self
      text = @pending + chunk
      @pending = ""
      if i = text.rindex('\e')
        m = SEQUENCE.match(text, i)
        if m.nil? || m.begin != i
          @pending = text[i..] if text.size - i < 256
          text = text[0, i]
        end
      end
      text = text.gsub(SEQUENCE) { |s| s.starts_with?("\e[") && s.ends_with?('m') ? s : "" }
      segment = String::Builder.new
      text.each_char do |c|
        if @return
          @return = false
          if c != '\n'
            segment = String::Builder.new
            @partial = ""
          end
        end
        case c
        when '\n'
          @partial += segment.to_s
          segment = String::Builder.new
          commit
        when '\r'
          @partial += segment.to_s
          segment = String::Builder.new
          @return = true
        when '\b'
          @partial += segment.to_s
          segment = String::Builder.new
          @partial = @partial[0...-1] unless @partial.empty?
        when '\t', '\e'
          segment << c
        else
          segment << c unless c.ord < 0x20 || c.ord == 0x7f
        end
      end
      @partial += segment.to_s
      self
    end

    # Adds *line* as a line of its own, after the line being written.
    def line(line : String) : Nil
      commit unless @partial.empty?
      @lines << line
      trim
    end

    def clear : Nil
      @lines.clear
      @partial = ""
      @pending = ""
      @return = false
    end

    # Returns the line being written, and takes it off.
    def take_partial : String
      taken = @partial
      @partial = ""
      @return = false
      taken
    end

    def text : String
      @partial.empty? ? @lines.join('\n') : (@lines + [@partial]).join('\n')
    end

    private def commit : Nil
      @lines << @partial
      @partial = ""
      trim
    end

    private def trim : Nil
      @lines.shift(@lines.size - @limit) if @lines.size > @limit
    end
  end
end
