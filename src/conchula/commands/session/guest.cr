module Conchula::Commands::Session
  # How a guest model ended.
  enum Outcome
    Quit
    Interrupt
    Timeout
    Gone
    Crash
  end

  # A model a client's command runs in a pane, with the command's context.
  class Guest
    getter model : TUI::Model
    getter context : Context
    # Whether the guest reads keys and takes the focus.
    getter? input : Bool
    # The pane the client asked for, nil for the focused one.
    getter pane : String?
    getter done = Channel(Outcome).new(1)
    # Why the model failed, when it raised.
    getter error : String? = nil
    @over = false

    def initialize(@model : TUI::Model, @context : Context, @pane : String?, *, @input : Bool)
    end

    # Ends the guest with *outcome*; later calls change nothing.
    def finish(outcome : Outcome) : Nil
      return if @over
      @over = true
      @done.send(outcome)
    end

    def over? : Bool
      @over
    end

    # Ends the guest as failed with *ex*.
    def crash(ex : Exception) : Nil
      @error ||= ex.message || ex.class.name
      finish(Outcome::Crash)
    end

    def init : TUI::Cmd?
      Conchula.with_context(@context) { @model.init }
    rescue ex
      crash(ex)
      nil
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      Conchula.with_context(@context) { @model.update(msg) }
    rescue ex
      crash(ex)
      nil
    end

    def view : String
      Conchula.with_context(@context) { @model.view }
    rescue ex
      crash(ex)
      ""
    end

    def pointer_shape(x : Int32, y : Int32) : VTUtil::PointerShape
      Conchula.with_context(@context) { @model.pointer_shape(x, y) }
    rescue ex
      crash(ex)
      VTUtil::PointerShape::Default
    end

    def text_cursor : TUI::TextCursor?
      Conchula.with_context(@context) { @model.text_cursor }
    rescue ex
      crash(ex)
      nil
    end

    def focused=(value : Bool) : Nil
      @model.focused = value
    end
  end
end
