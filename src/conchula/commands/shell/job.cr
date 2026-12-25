module Conchula::Commands::Shell
  # Output of a running command.
  class OutputMsg < TUI::Msg
    getter job : Int32
    getter text : String

    def initialize(@job : Int32, @text : String)
    end
  end

  # The end of a running command.
  class DoneMsg < TUI::Msg
    getter job : Int32
    getter status : Process::Status

    def initialize(@job : Int32, @status : Process::Status)
    end
  end

  # The moment to show how long the running command *job* has run.
  class TickMsg < TUI::Msg
    getter job : Int32

    def initialize(@job : Int32)
    end
  end

  # The moment to look at how the running command *job* uses its terminal.
  class ProbeMsg < TUI::Msg
    getter job : Int32

    def initialize(@job : Int32)
    end
  end

  # A command running on a pseudo-terminal.
  class Job
    getter id : Int32
    getter process : Process
    getter pty : Term::Pty
    # Whether a `ProbeMsg` is on its way.
    property? probing = false
    @held = ""
    @raw_since : Time::Instant? = nil

    # Sequences that switch to the screen full-screen programs draw on.
    SCREEN = /\e\[\?(?:1049|1047|47)h/
    # How long a program must read keys itself to count as interactive: a pager that quits at once because its
    # text fits does so only for a moment.
    RAW_SPAN = 80.milliseconds

    # Starts *argv* on a pseudo-terminal of *cols* by *rows*.
    #
    # Raises `Conchula::Error` when it cannot start.
    def initialize(@id : Int32, argv : Array(String), cols : Int32, rows : Int32)
      @pty = Term::Pty.new(cols, rows)
      @process = @pty.spawn(argv, Env.hosted)
    end

    # Returns the output that arrives within a moment of the next, or nil once the terminal closes.
    def read : String?
      @pty.read_text
    end

    # Keeps *text*, output that has not been shown.
    def hold(text : String) : Nil
      @held += text
    end

    # Returns the output kept so far, and forgets it.
    def take_held : String
      held = @held
      @held = ""
      held
    end

    # Returns whether the command reads keys itself or hides them, so its output may be a screen.
    def raw? : Bool
      @pty.raw?
    end

    # Returns whether the command needs a terminal of its own: it draws a full screen or keeps reading keys itself.
    def interactive? : Bool
      return true if SCREEN.matches?(@held)
      unless raw?
        @raw_since = nil
        return false
      end
      now = Time.instant
      now - (@raw_since ||= now) >= RAW_SPAN
    end

    # Sends *text* to the command's input.
    def write(text : String) : Nil
      @pty.write(text.to_slice)
    end

    # Sends *signal* to the job in the command's foreground, as ctrl+c does on a terminal.
    def signal(signal : Signal) : Nil
      @pty.signal(signal, @process)
    end

    def close : Nil
      @pty.close
    end
  end
end
