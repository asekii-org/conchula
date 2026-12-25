module Conchula::Commands::Session
  # A message for the guest it names, dropped once another guest has the pane.
  class GuestMsg < TUI::Msg
    getter guest : Guest
    getter msg : TUI::Msg

    def initialize(@guest : Guest, @msg : TUI::Msg)
    end
  end

  # A guest's command raised *error*.
  class CrashMsg < TUI::Msg
    getter error : Exception

    def initialize(@error : Exception)
    end
  end

  # Gives a pane to the guest.
  class ActivateMsg < TUI::Msg
    getter guest : Guest

    def initialize(@guest : Guest)
    end
  end

  # A request from a new connection.
  class RequestMsg < TUI::Msg
    getter request : Request

    def initialize(@request : Request)
    end
  end

  # A message the server sends itself from another fiber.
  class InboxMsg < TUI::Msg
    getter msg : TUI::Msg

    def initialize(@msg : TUI::Msg)
    end
  end

  # A command wants a pane for *guest*.
  class StartMsg < TUI::Msg
    getter guest : Guest

    def initialize(@guest : Guest)
    end
  end

  # Ends *guest* from outside its model.
  class EndMsg < TUI::Msg
    getter guest : Guest
    getter outcome : Outcome

    def initialize(@guest : Guest, @outcome : Outcome)
    end
  end

  # A run's client closed its connection.
  class GoneMsg < TUI::Msg
    getter run : Run

    def initialize(@run : Run)
    end
  end

  # Output on the log terminal, or nil once it closes.
  class LogMsg < TUI::Msg
    getter text : String?

    def initialize(@text : String?)
    end
  end

  # The end of the script.
  class ScriptDoneMsg < TUI::Msg
    getter status : Process::Status

    def initialize(@status : Process::Status)
    end
  end

  # The end of the session's block.
  class DoneMsg < TUI::Msg
  end

  # The end of the owner process, or the moment to end after the script.
  class StopMsg < TUI::Msg
  end
end
