module Conchula::Commands::Session
  # Panes that run the conchula commands of a script, with a log pane showing what the script prints.
  class Server < TUI::Model
    # How long running commands may take to clean up when the session ends.
    STOP_LIMIT = 1.second

    getter panes : TUI::Panes
    getter scrollback : Shell::Scrollback
    # How the script ended, once it has.
    getter status : Process::Status? = nil
    @slots = {} of String => Slot
    @log : Pager::Model
    @log_open = true
    @inbox = Channel(TUI::Msg).new(64)
    # The pane focused before a guest took one, to go back to.
    @before = {} of Guest => TUI::Leaf
    # `conchula session stop` runs, answered once the terminal is restored.
    @stoppers = [] of Run
    # Runs whose command has not ended.
    @runs = [] of Run
    # Hosts of the prompts this process shows itself.
    @hosts = [] of Host
    getter? ended = false

    # Called with the columns and rows of the log pane when they change.
    property on_log_resize : Proc(Int32, Int32, Nil)? = nil
    # Whether the block of the session ended, as opposed to the session being interrupted.
    getter? done = false
    @events = Events.new

    def initialize(layout : TUI::Node, @listener : UNIXServer, @pty : Term::Pty, @log_path : String, *,
                   @script : Process? = nil, @owner : Int64 = 0, scrollback : Int32 = 10_000,
                   border : Style = Style.new.foreground("240"))
      @scrollback = Shell::Scrollback.new(Math.max(scrollback, 1))
      @log = Pager::Model.new(Widgets::Viewport.new(0), "", Pager.renderer(""),
        match_style: Style.new.foreground("212").bold, match_highlight_style: Style.new.foreground("235").background("225"))
      @panes = TUI::Panes.new(layout)
      @panes.divider_style = border
      @panes.leaves.each do |leaf|
        slot = leaf.model.as(Slot)
        @slots[slot.name] = slot
        if Slot.terminal?(slot.name)
          slot.base = Widgets::Terminal.new([ENV["SHELL"]?.presence || "/bin/sh"], 80, 24, env: Env.session(@listener.path.to_s, @log_path))
        elsif slot.name == "log"
          slot.base = @log
          pty = @pty
          slot.on_resize = ->(w : Int32, h : Int32) { resize_log(Math.max(w, 1), Math.max(h - 1, 1)) }
        end
      end
      @panes.on_quit { |leaf, interrupted| quit(leaf, interrupted) }
    end

    def init : TUI::Cmd?
      cmds = [@panes.init, accept, read_log, inbox] of TUI::Cmd?
      if @script
        pty = @pty
        cmds << -> { ScriptDoneMsg.new(pty.wait).as(TUI::Msg?) }
      end
      cmds << watch_owner if @owner > 0
      TUI.batch(cmds)
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      case msg
      when RequestMsg
        TUI.batch(accept, request(msg.request))
      when InboxMsg
        TUI.batch(inbox, update(msg.msg))
      when StartMsg
        claim(msg.guest)
      when EndMsg
        end_guest(msg.guest, msg.outcome)
      when GoneMsg
        if guest = msg.run.guest
          end_guest(guest, Outcome::Gone)
        else
          msg.run.gone!
          nil
        end
      when LogMsg
        if text = msg.text
          @scrollback << text
          @log.content = @scrollback.text
          return read_log
        end
        @log_open = false
        (@status || @done) ? TUI::QUIT : nil
      when ScriptDoneMsg
        @status = msg.status
        @log_open ? TUI.tick(200.milliseconds) { StopMsg.new } : TUI::QUIT
      when DoneMsg
        @done = true
        @log_open ? TUI.tick(200.milliseconds) { StopMsg.new } : TUI::QUIT
      when StopMsg
        TUI::QUIT
      when TUI::KeyMsg
        interrupt(msg) || @panes.update(msg)
      else
        @panes.update(msg)
      end
    end

    def view : String
      @panes.view
    end

    def pointer_shape(x : Int32, y : Int32) : VTUtil::PointerShape
      @panes.pointer_shape(x, y)
    end

    def text_cursor : TUI::TextCursor?
      @panes.text_cursor
    end

    # Answers the runs that stopped the session; call once the terminal is restored.
    def stopped : Nil
      @slots.each_value(&.close)
      end_runs
      @stoppers.each(&.finish(0))
    end

    # Shows the prompts *context* runs in *pane*, or in the focused pane, until `#leave`.
    def host(context : Context, pane : String?) : Host
      context.pane = pane || focused_name
      host = Host.new(context, pane, @inbox)
      @ended ? host.gone! : (@hosts << host)
      host
    end

    def leave(host : Host) : Nil
      @hosts.delete(host)
    end

    # Ends the session, once the log has shown what is left of the output.
    def finish : Nil
      @inbox.send(DoneMsg.new) unless @ended
    end

    def emit(name : String, data : String) : Nil
      @events.emit(name, data)
    end

    def listen(socket : UNIXSocket, names : Array(String), count : Int32) : Nil
      @events.listen(socket, names, count)
    end

    # ctrl+c in a pane no guest uses interrupts the script, or ends a session that runs none.
    private def interrupt(msg : TUI::KeyMsg) : TUI::Cmd?
      return nil unless msg.key.to_s == "ctrl+c" && !@panes.pending?
      slot = @panes.focused.try(&.model.as?(Slot))
      return nil if slot.try { |s| s.guest || s.overlay || s.base.is_a?(Widgets::Terminal) }
      if script = @script
        @pty.signal(Signal::INT, script)
        -> { nil.as(TUI::Msg?) }
      else
        TUI::QUIT
      end
    end

    private def accept : TUI::Cmd
      listener = @listener
      -> {
        socket = listener.accept?
        socket ? RequestMsg.new(Session.read_request(socket)).as(TUI::Msg?) : nil
      }
    end

    private def inbox : TUI::Cmd
      channel = @inbox
      -> { InboxMsg.new(channel.receive).as(TUI::Msg?) }
    end

    private def read_log : TUI::Cmd
      pty = @pty
      -> { LogMsg.new(pty.read_text).as(TUI::Msg?) }
    end

    private def watch_owner : TUI::Cmd
      owner = @owner
      -> {
        while LibC.kill(owner.to_i32, 0) == 0
          sleep 100.milliseconds
        end
        StopMsg.new.as(TUI::Msg?)
      }
    end

    private def request(request : Request) : TUI::Cmd?
      socket = request.socket
      any = request.any
      kind = any.try(&.["t"]?).try(&.as_s?)
      unless kind == "run" && request.fds.size == 3
        request.fds.each { |fd| LibC.close(fd) }
        case kind
        when "info"
          socket.puts({t: "info", log: @log_path}.to_json) rescue nil
          socket.close rescue nil
          return nil
        when "emit"
          @events.emit(any.try(&.["name"]?).try(&.as_s?) || "", any.try(&.["data"]?).try(&.as_s?) || "")
          socket.puts("{}") rescue nil
          socket.close rescue nil
          return nil
        when "events"
          names = any.try(&.["names"]?).try(&.as_a?).try(&.compact_map(&.as_s?)) || [] of String
          @events.listen(socket, names, any.try(&.["count"]?).try(&.as_i?) || 0)
          return nil
        when "stop"
          return TUI::QUIT
        end
        socket.close rescue nil
        return nil
      end
      any = any.not_nil!
      argv = any["argv"]?.try(&.as_a?).try(&.map(&.as_s)) || [] of String
      vars = any["env"]?.try(&.as_h?).try(&.transform_values(&.as_s)) || {} of String => String
      run = Run.new(socket, argv, any["pane"]?.try(&.as_s?).presence, request.fds, vars,
        any["cwd"]?.try(&.as_s?).presence, @inbox)
      case argv[0, 2]
      when ["session", "stop"]
        @stoppers << run
        return TUI::QUIT
      when ["session", "run"], ["session", "start"], ["session", "serve"]
        run.context.stderr.puts "already in a session" rescue nil
        run.finish(1)
        return nil
      end
      # `term` starts its program before it gets a pane; `#activate` sets the pane it got.
      run.context.pane = run.pane || focused_name
      @runs << run
      spawn { execute(run) }
      -> {
        socket.read_byte rescue nil
        GoneMsg.new(run).as(TUI::Msg?)
      }
    end

    # Interrupts the commands and prompts still running, and gives the commands a moment to clean up.
    private def end_runs : Nil
      @ended = true
      @runs.each(&.gone!)
      hosts, @hosts = @hosts, [] of Host
      hosts.each(&.gone!)
      @events.close
      @runs.each { |run| run.guest.try(&.finish(Outcome::Gone)) }
      hosts.each { |host| host.guest.try(&.finish(Outcome::Gone)) }
      deadline = Time.instant + STOP_LIMIT
      while !@runs.empty? && Time.instant < deadline
        sleep 5.milliseconds
      end
    end

    # Runs *run*'s command in its context and sends the client its status.
    private def execute(run : Run) : Nil
      status = Conchula.with_context(run.context) do
        Conchula.main(run.argv)
      rescue ex
        run.context.stderr.puts(ex.message || ex.class.name) rescue nil
        1
      end
      run.finish(status)
    ensure
      @runs.delete(run)
    end

    # Gives *guest* the pane it asks for, or the focused one, adding a pane for a name the layout lacks.
    private def claim(guest : Guest) : TUI::Cmd?
      return nil if guest.over?
      name = guest.pane || focused_name
      if slot = @slots[name]?
        return activate(slot, guest) unless slot.guest
        slot.queue << guest
        return nil
      end
      slot = Slot.new(name)
      slot.temporary = true
      @slots[name] = slot
      cmd = @panes.add(TUI.pane(name, slot), @panes.focused, TUI::Axis::Row)
      TUI.batch(cmd, activate(slot, guest))
    end

    private def resize_log(cols : Int32, rows : Int32) : Nil
      @pty.resize(cols, rows)
      @on_log_resize.try(&.call(cols, rows))
    end

    private def focused_name : String
      @panes.focused.try(&.name) || "log"
    end

    private def activate(slot : Slot, guest : Guest) : TUI::Cmd?
      guest.context.pane = slot.name
      leaf = @panes[slot.name]
      cmds = [] of TUI::Cmd?
      if guest.input?
        if (focused = @panes.focused) && focused != leaf
          @before[guest] = focused
        end
        cmds << @panes.focus(leaf)
      end
      cmds << @panes.deliver(leaf, ActivateMsg.new(guest))
      TUI.batch(cmds)
    end

    private def quit(leaf : TUI::Leaf, interrupted : Bool) : TUI::Cmd?
      slot = leaf.model.as?(Slot) || return nil
      guest = slot.guest || return nil
      guest.finish(interrupted ? Outcome::Interrupt : Outcome::Quit)
      release(slot, guest)
    end

    private def end_guest(guest : Guest, outcome : Outcome) : TUI::Cmd?
      guest.finish(outcome)
      slot = @slots.each_value.find { |s| s.guest == guest || s.queue.includes?(guest) } || return nil
      if slot.guest == guest
        release(slot, guest)
      else
        slot.queue.delete(guest)
        nil
      end
    end

    # Takes the pane back from *guest*: the next guest waiting gets it, or a pane added for it goes.
    private def release(slot : Slot, guest : Guest) : TUI::Cmd?
      before = @before.delete(guest)
      slot.guest = nil
      while nxt = slot.queue.shift?
        return activate(slot, nxt) unless nxt.over?
      end
      cmds = [] of TUI::Cmd?
      if slot.temporary?
        @slots.delete(slot.name)
        cmds << @panes.close(@panes[slot.name])
      end
      if before && @panes.leaves.includes?(before)
        cmds << @panes.focus(before)
      end
      TUI.batch(cmds)
    end
  end
end
