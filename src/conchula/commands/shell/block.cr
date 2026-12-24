module Conchula::Commands::Shell
  # How a block shows its output: in a box that scrolls, whole, or not at all.
  enum Fold
    Box
    Full
    Header

    # Returns the next way, after `Header` the first.
    def succ : Fold
      Fold.from_value((value + 1) % 3)
    end
  end

  # How blocks start: `Auto` boxes long output but shows a failed command's whole, `All` boxes every block and
  # `None` shows every block whole.
  enum FoldPolicy
    Auto
    All
    None
  end

  # A command and its output.
  class Block
    # What made a block: a shell command, a `!` command in a terminal of its own, or one of the prompt's `/`
    # commands.
    enum Kind
      Shell
      Terminal
      Slash
    end

    getter id : Int32
    getter command : String
    property kind : Kind
    getter output : Scrollback
    property fold : Fold
    # Whether the user changed `#fold`, which the end of the command then leaves alone.
    property? folded_by_hand = false
    getter started = Time.instant
    getter elapsed : Time::Span? = nil
    getter note : String? = nil
    # The exit code, 128 and the signal's number for a command that a signal ended, or nil while it runs.
    getter code : Int32? = nil

    def initialize(@id : Int32, @command : String, @fold : Fold, limit : Int32, @kind : Kind = Kind::Shell)
      @output = Scrollback.new(limit)
    end

    delegate slash?, terminal?, to: @kind

    def running? : Bool
      @elapsed.nil?
    end

    # Returns whether the command ended with an exit code other than 0.
    def failed? : Bool
      !@code.in?(nil, 0)
    end

    # Ends the block with the exit code *code* and *note* shown beside the command.
    def finish(@code : Int32, @note : String? = nil) : Nil
      @elapsed = Time.instant - @started
    end

    # Returns the output lines, the line being written included, without blank lines at the end.
    def lines : Array(String)
      all = @output.partial.empty? ? @output.lines.dup : @output.lines + [@output.partial]
      while all.last?.try { |l| Ansi.strip(l).blank? }
        all.pop
      end
      all
    end
  end

  # The content lines of a block: its first header line, its first output line and its last line.
  record Span, header : Int32, body : Int32, last : Int32
end
