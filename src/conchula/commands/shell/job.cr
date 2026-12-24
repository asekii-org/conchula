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

  # A command running on a pseudo-terminal.
  class Job
    getter id : Int32
    getter process : Process
    getter pty : Term::Pty

    # Starts *argv* on a pseudo-terminal of *cols* by *rows*.
    #
    # Raises `Conchula::Error` when it cannot start.
    def initialize(@id : Int32, argv : Array(String), cols : Int32, rows : Int32)
      @pty = Term::Pty.new(cols, rows)
      @process = begin
        @pty.spawn(argv)
      rescue e
        @pty.close
        raise e
      end
      @pty.release
    end

    # Returns the output that arrives within a moment of the next, or nil once the terminal closes.
    def read : String?
      @pty.read_text
    end

    # Sends *text* to the command's input.
    def write(text : String) : Nil
      @pty.write(text.to_slice)
    end

    # Sends *signal* to the job in the command's foreground, as ctrl+c does on a terminal.
    def signal(signal : Signal) : Nil
      @pty.signal(signal) || Term.signal_group(@process, signal)
    end

    def close : Nil
      @pty.close
    end
  end
end
