module Conchula::Commands::Session
  # A pane of a session: the guest using it, else its own content (the log's pager).
  class Slot < TUI::Model
    getter name : String
    getter guest : Guest? = nil
    getter queue = Deque(Guest).new
    property base : TUI::Model? = nil
    # Called with the pane's new width and height.
    property on_resize : Proc(Int32, Int32, Nil)? = nil
    # Whether the server added the pane for a guest and removes it once no guest wants it.
    property? temporary = false
    getter width = 0
    getter height = 0
    # The terminal a guest's program runs on in place of the guest, and the request that started it.
    getter overlay : {Widgets::Terminal, TUI::ExecMsg}? = nil
    @focused = false

    def initialize(@name : String)
    end

    # Gives the pane to *guest*; a program the guest before ran on a terminal here ends.
    def guest=(guest : Guest?) : Guest?
      if guest != @guest && (overlay = @overlay)
        overlay[0].close
        @overlay = nil
      end
      @guest = guest
    end

    # Returns whether a pane named *name* runs a shell on a terminal while no guest has it.
    def self.terminal?(name : String) : Bool
      name.starts_with?("term")
    end

    def init : TUI::Cmd?
      @base.try(&.init)
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      cmd = handle(msg)
      # A guest that failed gives the pane back.
      (guest = @guest) && guest.over? ? TUI::QUIT : cmd
    end

    private def handle(msg : TUI::Msg) : TUI::Cmd?
      case msg
      when Widgets::Terminal::OutputMsg, Widgets::Terminal::ExitMsg
        terminal_msg(msg)
      when TUI::EdgeScroll::TickMsg
        # A guest's own ticks come as a GuestMsg, so this one is from a terminal here, which knows its own.
        TUI.batch(@overlay.try(&.[0].update(msg)), @base.try(&.update(msg)))
      when TUI::ResizeMsg
        @width = msg.width
        @height = msg.height
        @on_resize.try(&.call(@width, @height))
        cmds = [] of TUI::Cmd?
        @guest.try { |g| cmds << wrap(g, g.update(msg)) }
        @base.try { |b| cmds << b.update(msg) }
        @overlay.try { |(t, _)| cmds << t.update(msg) }
        TUI.batch(cmds)
      when ActivateMsg
        guest = @guest = msg.guest
        guest.focused = @focused
        cmds = [wrap(guest, guest.init), wrap(guest, guest.update(TUI::ResizeMsg.new(@width, @height)))] of TUI::Cmd?
        TUI.batch(cmds)
      when GuestMsg
        guest = msg.guest
        return nil unless guest == @guest
        case inner = msg.msg
        when TUI::QuitMsg
          guest.finish(Outcome::Quit)
          TUI::QUIT
        when TUI::InterruptMsg
          guest.finish(Outcome::Interrupt)
          TUI::QUIT
        when CrashMsg
          guest.crash(inner.error)
          TUI::QUIT
        when TUI::BatchMsg
          TUI.batch(inner.cmds.map { |c| wrap(guest, c).as(TUI::Cmd?) })
        when TUI::ExecMsg
          hand_over(guest, inner)
        when TUI::AskClipboardMsg, TUI::DragDrop::Request
          -> { inner.as(TUI::Msg?) }
        when TUI::SuspendMsg, TUI::PrintMsg, TUI::ScreenMsg
          # They would act on the whole session.
          nil
        else
          wrap(guest, guest.update(inner))
        end
      else
        if (overlay = @overlay) && input?(msg)
          overlay[0].update(msg)
        elsif guest = @guest
          wrap(guest, guest.update(msg))
        else
          @base.try(&.update(msg))
        end
      end
    end

    # Whether *msg* comes from the user, and so goes to the overlay alone.
    private def input?(msg : TUI::Msg) : Bool
      case msg
      when TUI::KeyMsg, TUI::PasteMsg, TUI::PointerMsg, TUI::DropDataMsg, TUI::DragEndMsg then true
      else                                                                                     false
      end
    end

    def view : String
      if overlay = @overlay
        return overlay[0].view
      end
      (guest = @guest) ? guest.view : (@base.try(&.view) || "")
    end

    def pointer_shape(x : Int32, y : Int32) : VTUtil::PointerShape
      if overlay = @overlay
        overlay[0].pointer_shape(x, y)
      elsif guest = @guest
        guest.pointer_shape(x, y)
      elsif base = @base
        base.pointer_shape(x, y)
      else
        VTUtil::PointerShape::Default
      end
    end

    def text_cursor : TUI::TextCursor?
      if overlay = @overlay
        overlay[0].text_cursor
      elsif guest = @guest
        guest.text_cursor
      else
        @base.try(&.text_cursor)
      end
    end

    def focused=(value : Bool) : Nil
      @focused = value
      @base.try(&.focused = value)
      @guest.try(&.focused = value)
      @overlay.try(&.[0].focused = value)
    end

    # Ends the programs on the pane's terminals.
    def close : Nil
      @overlay.try(&.[0].close)
      @overlay = nil
      @base.as?(Widgets::Terminal).try(&.close)
    end

    # Runs the program *msg* asks for on a terminal in place of *guest*, in its context, and answers *guest* once
    # it ends.
    private def hand_over(guest : Guest, msg : TUI::ExecMsg) : TUI::Cmd?
      term = begin
        Conchula.with_context(guest.context) do
          Widgets::Terminal.new(msg.argv, Math.max(@width, 1), Math.max(@height, 1))
        end
      rescue Error
        return wrap(guest, -> { msg.callback.call(false) })
      end
      term.focused = @focused
      @overlay = {term, msg}
      term.init
    end

    # Gives *msg* to the terminal it belongs to; when the overlay's program ends, its guest gets the answer.
    private def terminal_msg(msg : Widgets::Terminal::OutputMsg | Widgets::Terminal::ExitMsg) : TUI::Cmd?
      if (overlay = @overlay) && overlay[0].id == msg.id
        term, exec = overlay
        cmd = term.update(msg)
        return cmd unless cmd == TUI::QUIT
        @overlay = nil
        term.close
        success = term.status.try(&.success?) || false
        guest = @guest || return nil
        return wrap(guest, -> { exec.callback.call(success) })
      end
      base = @base.as?(Widgets::Terminal) || return nil
      cmd = base.update(msg)
      cmd == TUI::QUIT ? nil : cmd
    end

    # Returns *cmd* run in *guest*'s context with its answer addressed to *guest*.
    private def wrap(guest : Guest, cmd : TUI::Cmd?) : TUI::Cmd?
      return nil unless cmd
      context = guest.context
      -> {
        Conchula.with_context(context) do
          msg = cmd.call
          msg ? GuestMsg.new(guest, msg).as(TUI::Msg?) : nil
        rescue ex
          GuestMsg.new(guest, CrashMsg.new(ex)).as(TUI::Msg?)
        end
      }
    end
  end
end
