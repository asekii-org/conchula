require "socket"

module Gum::Commands
  # `gum session`: a screen of panes that gum commands of a script draw in.
  module Session
    # `gum session run`: runs a command with its output in the log pane and its gum commands in panes, then prints
    # the log and exits as the command did.
    def self.run(v : CLI::Values) : Nil
      argv = v.strings("command")
      raise Error.new("provide a command to run") if argv.empty?
      layout = Layout.parse(v.string("layout"))
      path = socket_path
      listener = UNIXServer.new(path)
      pty = Term::Pty.like(STDERR) || Term::Pty.new(80, 24)
      log = Term.tty_name(pty.slave) || raise Error.new("no name for the pseudo-terminal")
      script = begin
        with_env({"GUM_SESSION" => path, "GUM_SESSION_LOG" => log}) do
          Term::Session.new(argv, log, input: false)
        end
      rescue e
        listener.close
        pty.close
        raise e
      end
      pty.slave.close
      model = Server.new(layout, listener, pty, log, script: script, scrollback: v.int("scrollback"))
      begin
        TUI::Program.new(model, alt_screen: true, mouse: true, drag: true).run
      ensure
        listener.close
        File.delete?(path)
        script.signal(Signal::HUP) unless model.status
        pty.close
      end
      text = model.scrollback.text
      STDOUT.puts text unless text.empty?
      status = model.status
      code = status.try { |s| s.exit_code? || 128 + (s.exit_signal?.try(&.value) || 0) } || 130
      raise Exit.new(code) unless code == 0
    end

    # `gum session start`: starts a session server in the background and prints the shell lines that point later
    # gum commands at it.
    def self.start(v : CLI::Values) : Nil
      path = socket_path
      owner = v.int("owner")
      owner = Process.ppid.to_i32 if owner <= 0
      exe = Process.executable_path || raise Error.new("cannot find the gum executable")
      Process.new(exe, ["session", "serve", "--socket", path, "--layout", v.string("layout"), "--owner", owner.to_s,
                        "--scrollback", v.int("scrollback").to_s],
        input: Process::Redirect::Close, output: Process::Redirect::Close, error: Process::Redirect::Close)
      log = nil
      deadline = Time.instant + 3.seconds
      while Time.instant < deadline
        break if log = query(path, {t: "info"}.to_json).try { |a| a["log"]?.try(&.as_s?) }
        sleep 20.milliseconds
      end
      raise Error.new("the session server did not start") unless log
      STDOUT.puts "export GUM_SESSION=#{Process.quote(path)}"
      STDOUT.puts "export GUM_SESSION_LOG=#{Process.quote(log)}"
      # Ends the session before the shell takes the terminal back, should the script exit without `stop`.
      STDOUT.puts "trap #{Process.quote("#{Process.quote(exe)} session stop")} EXIT"
    end

    # `gum session stop`: ends the session `GUM_SESSION` names.
    def self.stop(v : CLI::Values) : Nil
      path = ENV["GUM_SESSION"]?.presence || raise Error.new("no session: GUM_SESSION is not set")
      socket = begin
        UNIXSocket.new(path)
      rescue Socket::Error
        File.delete?(path)
        return
      end
      socket.puts({t: "stop"}.to_json)
      socket.flush
      # The server closes the connection as it ends.
      socket.gets rescue nil
      socket.close
    end

    # `gum session serve`: the server `start` runs, drawing on the terminal and ending with its owner process.
    def self.serve(v : CLI::Values) : Nil
      path = v.string("socket")
      layout = Layout.parse(v.string("layout"))
      # A server left in the background once its script ends must not stop on its last writes.
      Signal::TTIN.ignore
      Signal::TTOU.ignore
      tty = File.open("/dev/tty", "w")
      listener = UNIXServer.new(path)
      pty = Term::Pty.like(tty) || Term::Pty.new(80, 24)
      log = Term.tty_name(pty.slave) || raise Error.new("no name for the pseudo-terminal")
      model = Server.new(layout, listener, pty, log, owner: v.int("owner").to_i64, scrollback: v.int("scrollback"))
      begin
        TUI::Program.new(model, output: tty, alt_screen: true, mouse: true, drag: true).run
      ensure
        listener.close
        File.delete?(path)
        pty.close
        tty.close
      end
    end

    # Returns a new socket path in the user's runtime directory, after removing sockets no server listens on.
    def self.socket_path : String
      dir = ENV["XDG_RUNTIME_DIR"]?.presence || File.join(Dir.tempdir, "gum-#{LibC.getuid}")
      Dir.mkdir_p(dir, 0o700)
      Dir.glob(File.join(dir, "gum-session-*.sock")).each do |old|
        UNIXSocket.new(old).close
      rescue Socket::Error
        File.delete?(old)
      end
      File.join(dir, "gum-session-#{Process.pid}-#{Random.rand(1_000_000)}.sock")
    end

    # Sends *line* to the server at *path* and returns its answer, or nil when none answers.
    def self.query(path : String, line : String) : JSON::Any?
      socket = UNIXSocket.new(path)
      socket.puts line
      socket.flush
      answer = socket.gets
      socket.close
      answer ? JSON.parse(answer) : nil
    rescue Socket::Error | IO::Error | JSON::ParseException
      nil
    end

    private def self.with_env(vars : Hash(String, String), &)
      old = vars.keys.to_h { |k| {k, ENV[k]?} }
      vars.each { |k, v| ENV[k] = v }
      yield
    ensure
      old.try &.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    end

    # Reads layouts such as `row(log, column(menu:10, preview):40%)`: `row`, `column` and `stack` hold panes
    # and other layouts; a size after `:` is a number of cells, a percentage or `Nfr` for a weighted share of the
    # rest, which is the default.
    module Layout
      # Returns the layout *text* describes, with a `Slot` for each pane.
      #
      # Raises `Gum::Error` when *text* is no layout.
      def self.parse(text : String) : TUI::Node
        text = "log" if text.strip.empty?
        parser = Parser.new(text)
        node = parser.node
        parser.finish
        names = [] of String
        node.each_leaf do |l|
          raise Error.new("layout: pane #{l.name} appears twice") if names.includes?(l.name)
          names << l.name
        end
        node
      end

      # :nodoc:
      class Parser
        @pos = 0

        def initialize(@text : String)
        end

        def node : TUI::Node
          skip
          name = word
          raise error("expected a pane name or row, column or stack") if name.empty?
          skip
          result = if peek == '(' && name.in?("row", "column", "stack")
                   @pos += 1
                   children = [node] of TUI::Node
                   loop do
                     skip
                     break unless peek == ','
                     @pos += 1
                     children << node
                   end
                   expect(')')
                   case name
                   when "row"    then TUI::Split.new(TUI::Axis::Row, children)
                   when "column" then TUI::Split.new(TUI::Axis::Column, children)
                   else               TUI::Stack.new(children)
                   end
                 else
                   TUI::Leaf.new(name, Slot.new(name))
                 end
          skip
          if peek == ':'
            @pos += 1
            result.size = size
          end
          result
        end

        def finish : Nil
          skip
          raise error("unexpected #{peek}") if @pos < @text.size
        end

        private def size : TUI::Size
          skip
          start = @pos
          while (c = peek) && (c.ascii_number? || c == '.')
            @pos += 1
          end
          number = @text[start...@pos].to_f? || raise error("expected a size")
          if peek == '%'
            @pos += 1
            TUI::Size.ratio(number / 100)
          elsif @text[@pos, 2]? == "fr"
            @pos += 2
            TUI::Size.fill(number)
          else
            TUI::Size.cells(number.to_i)
          end
        end

        private def word : String
          start = @pos
          while (c = peek) && (c.ascii_alphanumeric? || c.in?('-', '_'))
            @pos += 1
          end
          @text[start...@pos]
        end

        private def expect(c : Char) : Nil
          raise error("expected #{c}") unless peek == c
          @pos += 1
        end

        private def skip : Nil
          while peek.try(&.whitespace?)
            @pos += 1
          end
        end

        private def peek : Char?
          @text[@pos]?
        end

        private def error(message : String) : Error
          Error.new("layout: #{message} at #{@pos + 1} in #{@text.inspect}")
        end
      end
    end

    # A client of the server: one gum command and its socket.
    class Client
      getter socket : UNIXSocket
      property pane : String? = nil
      property? mouse = false
      # Whether the client reads keys and takes the focus.
      property? input = true

      def initialize(@socket : UNIXSocket)
      end

      # Sends *msg* to the client.
      def send(msg : TUI::Msg) : Nil
        line = TUI::Wire.encode(msg) || return
        @socket.puts line
        @socket.flush
      rescue IO::Error
      end

      # Sends a line of JSON to the client.
      def reply(line : String) : Nil
        @socket.puts line
        @socket.flush
      rescue IO::Error
      end

      def close : Nil
        @socket.close
      rescue IO::Error
      end
    end

    # A pane of a session: the last frame of the client using it, else its own content (the log's pager).
    class Slot < TUI::Model
      getter name : String
      getter client : Client?
      getter queue = Deque(Client).new
      property base : TUI::Model? = nil
      # Called with the pane's new width and height.
      property on_resize : Proc(Int32, Int32, Nil)? = nil
      # Whether the server added the pane for a client and removes it once no client wants it.
      property? temporary = false
      getter width = 0
      getter height = 0
      @frame = ""

      def initialize(@name : String)
      end

      # Gives the pane to *client* and tells it the size.
      def client=(client : Client?) : Nil
        @client = client
        @frame = ""
        client.send(TUI::ResizeMsg.new(@width, @height)) if client && @width > 0
      end

      def frame=(view : String) : Nil
        @frame = view
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        if msg.is_a?(TUI::ResizeMsg)
          @width = msg.width
          @height = msg.height
          @on_resize.try(&.call(@width, @height))
          @client.try(&.send(msg))
          return @base.try(&.update(msg))
        end
        if client = @client
          client.send(msg) unless msg.is_a?(TUI::MouseMsg) && !client.mouse?
          return nil
        end
        @base.try(&.update(msg))
      end

      def view : String
        @client ? @frame : (@base.try(&.view) || "")
      end

      def focused=(value : Bool) : Nil
        @base.try(&.focused = value)
      end
    end

    # A new connection.
    class ConnectedMsg < TUI::Msg
      getter client : Client

      def initialize(@client : Client)
      end
    end

    # A line from a client, or nil once it is gone.
    class LineMsg < TUI::Msg
      getter client : Client
      getter line : String?

      def initialize(@client : Client, @line : String?)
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

    # The end of the owner process, or the moment to end after the script.
    class EndMsg < TUI::Msg
    end

    # Panes that serve gum commands, with a log pane showing what the script prints.
    class Server < TUI::Model
      getter panes : TUI::Panes
      getter scrollback : Shell::Scrollback
      # How the script ended, once it has.
      getter status : Process::Status? = nil
      @slots = {} of String => Slot
      @log : Pager::Model
      @log_open = true
      # The pane focused before a client took one, to go back to.
      @before = {} of Client => TUI::Leaf

      def initialize(layout : TUI::Node, @listener : UNIXServer, @pty : Term::Pty, @log_path : String, *,
                     @script : Term::Session? = nil, @owner : Int64 = 0, scrollback : Int32 = 10_000)
        @scrollback = Shell::Scrollback.new(Math.max(scrollback, 1))
        @log = Pager::Model.new(Widgets::Viewport.new(0), "", Pager.renderer(""), rendered: false,
          show_line_numbers: false, line_number_style: Style.new, soft_wrap: true,
          match_style: Style.new.foreground("212").bold, match_highlight_style: Style.new.foreground("235").background("225"))
        @panes = TUI::Panes.new(layout)
        @panes.leaves.each do |leaf|
          slot = leaf.model.as(Slot)
          @slots[slot.name] = slot
          if slot.name == "log"
            slot.base = @log
            pty = @pty
            slot.on_resize = ->(w : Int32, h : Int32) { pty.resize(Math.max(w, 1), Math.max(h - 1, 1)); nil }
          end
        end
        @panes.on_quit { |_, _| nil }
      end

      def init : TUI::Cmd?
        cmds = [@panes.init, accept, read_log] of TUI::Cmd?
        if script = @script
          cmds << ->{ ScriptDoneMsg.new(script.wait).as(TUI::Msg?) }
        end
        cmds << watch_owner if @owner > 0
        TUI.batch(cmds)
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when ConnectedMsg
          TUI.batch(accept, read(msg.client))
        when LineMsg
          line(msg.client, msg.line)
        when LogMsg
          if text = msg.text
            @scrollback << text
            @log.content = @scrollback.text
            return read_log
          end
          @log_open = false
          @status ? TUI::QUIT : nil
        when ScriptDoneMsg
          @status = msg.status
          @log_open ? TUI.tick(200.milliseconds) { EndMsg.new } : TUI::QUIT
        when EndMsg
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

      # ctrl+c in a pane no client uses interrupts the script, or ends a session that runs none.
      private def interrupt(msg : TUI::KeyMsg) : TUI::Cmd?
        return nil unless msg.key.to_s == "ctrl+c" && !@panes.pending?
        slot = @panes.focused.try(&.model.as?(Slot))
        return nil if slot.try(&.client)
        if script = @script
          script.signal(Signal::INT)
          ->{ nil.as(TUI::Msg?) }
        else
          TUI::QUIT
        end
      end

      private def accept : TUI::Cmd
        listener = @listener
        ->{
          socket = listener.accept?
          socket ? ConnectedMsg.new(Client.new(socket)).as(TUI::Msg?) : nil
        }
      end

      private def read(client : Client) : TUI::Cmd
        ->{
          line = begin
            client.socket.gets
          rescue IO::Error
            nil
          end
          LineMsg.new(client, line).as(TUI::Msg?)
        }
      end

      private def read_log : TUI::Cmd
        pty = @pty
        ->{ LogMsg.new(pty.read_text).as(TUI::Msg?) }
      end

      private def watch_owner : TUI::Cmd
        owner = @owner
        ->{
          while LibC.kill(owner.to_i32, 0) == 0
            sleep 100.milliseconds
          end
          EndMsg.new.as(TUI::Msg?)
        }
      end

      private def line(client : Client, line : String?) : TUI::Cmd?
        return release(client) unless line
        any = begin
          JSON.parse(line)
        rescue JSON::ParseException
          return read(client)
        end
        case any["t"]?.try(&.as_s?)
        when "info"
          client.reply({t: "info", log: @log_path}.to_json)
          read(client)
        when "stop"
          TUI::QUIT
        when "hello"
          client.mouse = any["mouse"]?.try(&.as_bool?) || false
          client.input = any["input"]?.try(&.as_bool?) != false
          TUI.batch(claim(client, any["pane"]?.try(&.as_s?).presence), read(client))
        when "frame"
          if (slot = slot_of(client)) && slot.client == client
            slot.frame = any["view"]?.try(&.as_s?) || ""
          end
          read(client)
        when "bye"
          release(client)
        else
          read(client)
        end
      end

      # Gives *client* the pane *name*, or the focused one, adding a pane for a name the layout lacks.
      private def claim(client : Client, name : String?) : TUI::Cmd?
        name ||= @panes.focused.try(&.name) || "log"
        client.pane = name
        if slot = @slots[name]?
          return activate(slot, client) unless slot.client
          slot.queue << client
          return nil
        end
        slot = Slot.new(name)
        slot.temporary = true
        @slots[name] = slot
        leaf = TUI.pane(name, slot)
        cmd = @panes.add(leaf, @panes.focused, TUI::Axis::Row)
        TUI.batch(cmd, activate(slot, client))
      end

      private def activate(slot : Slot, client : Client) : TUI::Cmd?
        slot.client = client
        return nil unless client.input?
        leaf = @panes[slot.name]
        if (focused = @panes.focused) && focused != leaf
          @before[client] = focused
        end
        @panes.focus(leaf)
      end

      # Takes the pane back from *client*: the next client waiting gets it, or a pane added for it goes.
      private def release(client : Client) : TUI::Cmd?
        client.close
        slot = slot_of(client) || return nil
        before = @before.delete(client)
        unless slot.client == client
          slot.queue.delete(client)
          return nil
        end
        if nxt = slot.queue.shift?
          slot.client = nil
          return activate(slot, nxt)
        end
        slot.client = nil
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

      private def slot_of(client : Client) : Slot?
        client.pane.try { |n| @slots[n]? }
      end
    end
  end
end
