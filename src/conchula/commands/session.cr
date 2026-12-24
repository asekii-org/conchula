require "socket"

module Conchula::Commands
  # `conchula session`: a screen of panes that conchula commands of a script draw in.
  module Session
    # `conchula session run`: runs a command with its output in the log pane and its conchula commands in panes, then prints
    # the log and exits as the command did.
    def self.run(v : CLI::Values) : Nil
      argv = v.strings("command")
      raise Error.new("provide a command to run") if argv.empty?
      layout = Layout.parse(v.string("layout"))
      path = socket_path
      listener = UNIXServer.new(path)
      pty = Term::Pty.like(STDERR) || Term::Pty.new(80, 24)
      log = pty.name
      script = begin
        pty.spawn(argv, Env.session(path, log), input: false)
      rescue e
        listener.close
        pty.close
        raise e
      end
      pty.release
      model = Server.new(layout, listener, pty, log, script: script, scrollback: v.int("scrollback"),
        border: v.style("border."))
      begin
        TUI::Program.new(model, alt_screen: true, mouse: true, drag: true, self_ending: true).run
      ensure
        model.try(&.stopped)
        listener.close
        File.delete?(path)
        Term.signal_group(script, Signal::HUP) unless model.status
        pty.close
      end
      text = model.scrollback.text
      STDOUT.puts text unless text.empty?
      status = model.status
      code = status.try { |s| s.exit_code? || 128 + (s.exit_signal?.try(&.value) || 0) } || 130
      raise Exit.new(code) unless code == 0
    end

    # `conchula session start`: starts a session server in the background and prints the shell lines that point later
    # conchula commands at it.
    def self.start(v : CLI::Values) : Nil
      # The server has no stderr, so a bad layout must be reported here.
      Layout.parse(v.string("layout"))
      path = socket_path
      owner = v.int("owner")
      owner = Process.ppid.to_i32 if owner <= 0
      exe = Process.executable_path || raise Error.new("cannot find the conchula executable")
      Process.new(exe, ["session", "serve", "--socket", path, "--layout", v.string("layout"), "--owner", owner.to_s,
                        "--scrollback", v.int("scrollback").to_s] + v.style_args("border."),
        input: Process::Redirect::Close, output: Process::Redirect::Close, error: Process::Redirect::Close)
      log = nil
      deadline = Time.instant + 3.seconds
      while Time.instant < deadline
        break if log = query(path, {t: "info"}.to_json).try { |a| a["log"]?.try(&.as_s?) }
        sleep 20.milliseconds
      end
      raise Error.new("the session server did not start") unless log
      Env.session(path, log).each { |name, value| STDOUT.puts "export #{name}=#{Process.quote(value)}" }
      # Ends the session before the shell takes the terminal back, should the script exit without `stop`.
      STDOUT.puts "trap #{Process.quote("#{Process.quote(exe)} session stop")} EXIT"
    end

    # `conchula session stop`: ends the session `CONCHULA_SESSION` names.
    def self.stop(v : CLI::Values) : Nil
      path = Env.fetch(ENV, "CONCHULA_SESSION").presence || raise Error.new("no session: CONCHULA_SESSION is not set")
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

    # `conchula session serve`: the server `start` runs, drawing on the terminal and ending with its owner process.
    def self.serve(v : CLI::Values) : Nil
      path = v.string("socket")
      layout = Layout.parse(v.string("layout"))
      # A server left in the background once its script ends must not stop on its last writes.
      Signal::TTIN.ignore
      Signal::TTOU.ignore
      tty = File.open("/dev/tty", "w")
      listener = UNIXServer.new(path)
      pty = Term::Pty.like(tty) || Term::Pty.new(80, 24)
      log = pty.name
      model = Server.new(layout, listener, pty, log, owner: v.int("owner").to_i64, scrollback: v.int("scrollback"),
        border: v.style("border."))
      begin
        TUI::Program.new(model, output: tty, alt_screen: true, mouse: true, drag: true).run
      ensure
        model.try(&.stopped)
        listener.close
        File.delete?(path)
        pty.close
        tty.close
      end
    end

    # Returns a new socket path in the user's runtime directory, after removing sockets no server listens on.
    def self.socket_path : String
      dir = ENV["XDG_RUNTIME_DIR"]?.presence || File.join(Dir.tempdir, "conchula-#{LibC.getuid}")
      Dir.mkdir_p(dir, 0o700)
      Dir.glob(File.join(dir, "conchula-session-*.sock")).each do |old|
        UNIXSocket.new(old).close
      rescue Socket::Error
        File.delete?(old)
      end
      File.join(dir, "conchula-session-#{Process.pid}-#{Random.rand(1_000_000)}.sock")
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

    # Reads layouts such as `row(log, box(menu, title="Deploy"):40%:20..60, gap=1)`.
    #
    # `row`, `column` and `stack` hold panes and other layouts; `box` draws a border around one. A size after `:` is a
    # number of cells, a percentage or `Nfr` for a weighted share of the rest, which is the default. `MIN..MAX` after a
    # second `:` limits the size to that many cells; either number may be left out.
    #
    # Options follow the panes: `border=NAME`, `title="TEXT"` and `padding="TOP RIGHT BOTTOM LEFT"` on `box`, `row` and
    # `column`, and `gap=CELLS` on `row` and `column`, which replaces the divider line with blank cells.
    # `titles=rows` on `stack` gives each title its own row instead of a tab.
    module Layout
      # Returns the layout *text* describes, with a `Slot` for each pane.
      #
      # Raises `Conchula::Error` when *text* is no layout.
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
        # The containers and the options each takes.
        OPTIONS = {
          "row"    => %w(border title padding gap),
          "column" => %w(border title padding gap),
          "stack"  => %w(titles),
          "box"    => %w(border title padding),
        }

        # The largest number an option or limit takes.
        MAX_CELLS = 9999

        @pos = 0

        def initialize(@text : String)
        end

        def node : TUI::Node
          skip
          name = word
          raise error("expected a pane name or #{OPTIONS.keys.join(", ")}") if name.empty?
          skip
          result = peek == '(' && OPTIONS.has_key?(name) ? container(name) : TUI::Leaf.new(name, Slot.new(name))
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

        # Reads the panes and options in the parentheses after *name*.
        private def container(name : String) : TUI::Node
          @pos += 1
          children = [] of TUI::Node
          seen = [] of String
          border = name == "box" ? Border::ROUNDED : Border::NONE
          title = ""
          title_at = 0
          padding = {0, 0, 0, 0}
          gap = nil.as(Int32?)
          titles = TUI::Stack::Titles::Tabs
          loop do
            skip
            start = @pos
            key = word
            skip
            if key.empty? || peek != '='
              @pos = start
              raise error("expected an option, as panes come before options") unless seen.empty?
              raise error("box holds a single pane or layout") if name == "box" && children.size == 1
              children << node
            else
              raise error("expected a pane before #{key}=", start) if children.empty?
              check_option(name, key, seen, start)
              seen << key
              @pos += 1
              skip
              at = @pos
              text = value(key)
              case key
              when "border"  then border = named_border(text, at)
              when "title"   then title, title_at = title_text(text, at), start
              when "padding" then padding = sides(text, at)
              when "titles"  then titles = titles_named(text, at)
              when "gap"     then gap = cells(text) || raise error("gap takes a number of cells up to #{MAX_CELLS}", at)
              end
            end
            skip
            break unless peek == ','
            @pos += 1
          end
          expect(')')
          return TUI::Stack.new(children, titles: titles) if name == "stack"
          raise error("title needs a border", title_at) if border.none? && seen.includes?("title")

          axis = name == "column" ? TUI::Axis::Column : TUI::Axis::Row
          split = TUI::Split.new(axis, children, frame: border, gap: gap, padding: padding)
          split.heading = title
          split
        end

        private def check_option(name : String, key : String, seen : Array(String), at : Int32) : Nil
          known = OPTIONS[name]
          unless known.includes?(key)
            raise error("unknown option #{key}, as #{name} takes #{known.join(", ")}", at)
          end
          raise error("#{key} is given twice", at) if seen.includes?(key)
        end

        # Reads an option's value: quoted, or bare up to a comma, parenthesis or space.
        private def value(key : String) : String
          start = @pos
          if (quote = peek) && quote.in?('"', '\'')
            stop = @text.index(quote, start + 1) || raise error("unclosed quote", start)
            @pos = stop + 1
            return @text[start + 1...stop]
          end
          while (c = peek) && !c.whitespace? && !c.in?(',', ')')
            @pos += 1
          end
          raise error("expected a value for #{key}", start) if @pos == start
          @text[start...@pos]
        end

        private def titles_named(text : String, at : Int32) : TUI::Stack::Titles
          case text
          when "tabs" then TUI::Stack::Titles::Tabs
          when "rows" then TUI::Stack::Titles::Rows
          else             raise error("titles takes tabs, rows", at)
          end
        end

        private def named_border(text : String, at : Int32) : Border
          Border::NAMED[text]? || raise error("border takes #{Border::NAMED.keys.join(", ")}", at)
        end

        private def title_text(text : String, at : Int32) : String
          raise error("title takes a single line of plain text", at) if text.each_char.any?(&.control?)
          text
        end

        # Reads *text* as one, two or four numbers, as `--padding` does.
        private def sides(text : String, at : Int32) : {Int32, Int32, Int32, Int32}
          n = text.split.compact_map { |part| cells(part) }
          if n.size == text.split.size
            case n.size
            when 1 then return {n[0], n[0], n[0], n[0]}
            when 2 then return {n[0], n[1], n[0], n[1]}
            when 4 then return {n[0], n[1], n[2], n[3]}
            end
          end
          raise error("padding takes 1, 2 or 4 numbers of cells up to #{MAX_CELLS}", at)
        end

        private def cells(text : String) : Int32?
          return if text.empty? || !text.each_char.all?(&.ascii_number?)
          text.to_i?.try { |n| n if n <= MAX_CELLS }
        end

        # Reads a size and the limits that may follow it.
        private def size : TUI::Size
          share = length
          skip
          return share unless peek == ':'
          @pos += 1
          skip
          start = @pos
          min = limit
          raise error("expected limits such as 20..60", start) unless @text[@pos, 2]? == ".."
          @pos += 2
          max = limit
          raise error("expected limits such as 20..60", start) unless min || max
          raise error("the limit #{min}..#{max} ends below its start", start) if min && max && min > max
          TUI::Size.new(share.kind, share.value, min: min || 0, max: max)
        end

        private def limit : Int32?
          start = @pos
          while peek.try(&.ascii_number?)
            @pos += 1
          end
          return if @pos == start
          cells(@text[start...@pos]) || raise error("a limit is at most #{MAX_CELLS} cells", start)
        end

        private def length : TUI::Size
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
            raise error("the size is too large", start) if number > Int32::MAX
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

        private def error(message : String, at : Int32 = @pos) : Error
          Error.new("layout: #{message} at #{at + 1} in #{@text.inspect}")
        end
      end
    end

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

      def focused=(value : Bool) : Nil
        @model.focused = value
      end
    end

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
          else
            wrap(guest, guest.update(inner))
          end
        else
          if (overlay = @overlay) && (msg.is_a?(TUI::KeyMsg) || msg.is_a?(TUI::MouseMsg) || msg.is_a?(TUI::PasteMsg))
            overlay[0].update(msg)
          elsif guest = @guest
            wrap(guest, guest.update(msg))
          else
            @base.try(&.update(msg))
          end
        end
      end

      def view : String
        if overlay = @overlay
          return overlay[0].view
        end
        (guest = @guest) ? guest.view : (@base.try(&.view) || "")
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
        return -> { GuestMsg.new(guest, TUI::QuitMsg.new).as(TUI::Msg?) } if cmd == TUI::QUIT
        return -> { GuestMsg.new(guest, TUI::InterruptMsg.new).as(TUI::Msg?) } if cmd == TUI::INTERRUPT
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

    # A conchula command a client sent: its arguments and context, and the connection its status goes back on.
    class Run
      include TUI::Host

      getter socket : UNIXSocket
      getter argv : Array(String)
      getter pane : String?
      getter context : Context
      # The guest the command runs now, if any.
      getter guest : Guest? = nil
      @finished = false
      @gone = false

      # Takes the client's *fds* (stdin, stdout, stderr) for the command.
      def initialize(@socket : UNIXSocket, @argv : Array(String), @pane : String?, fds : Array(Int32),
                     vars : Hash(String, String), dir : String?, @inbox : Channel(TUI::Msg))
        streams = fds.map { |fd| IO::FileDescriptor.new(handle: Run.own(fd), close_on_finalize: false) }
        @context = Context.new(streams[0], streams[1], streams[2], vars, dir)
        @context.host = self
      end

      # Returns a descriptor for *fd* the server can wait on without stopping: on Linux a pipe opens again,
      # non-blocking, through `/proc` (a new open file description, so the script's own stays as it was); other
      # descriptors stay blocking.
      def self.own(fd : Int32) : Int32
        {% if flag?(:linux) %}
          stat = uninitialized LibC::Stat
          if LibC.fstat(fd, pointerof(stat)) == 0 && stat.st_mode & LibC::S_IFMT == LibC::S_IFIFO
            mode = LibC.fcntl(fd, LibC::F_GETFL) & 3 # O_ACCMODE
            copy = LibC.open("/proc/self/fd/#{fd}", mode | LibC::O_NONBLOCK | LibC::O_CLOEXEC)
            if copy >= 0
              LibC.close(fd)
              return copy
            end
          end
        {% end %}
        fd
      end

      # Marks the client as gone: a command still reading its input stops, and one not yet in a pane never gets
      # one.
      def gone! : Nil
        @gone = true
        @context.stdin.close rescue nil
      end

      # Runs *program*'s model in a pane of the session until it quits.
      def run(program : TUI::Program) : Nil
        raise Aborted.new if @gone
        guest = Guest.new(program.model, @context, @pane, input: program.input?)
        @guest = guest
        @inbox.send(StartMsg.new(guest))
        outcome = if (span = program.timeout) > Time::Span.zero
                    select
                    when o = guest.done.receive
                      o
                    when timeout(span)
                      @inbox.send(EndMsg.new(guest, Outcome::Timeout))
                      guest.done.receive
                    end
                  else
                    guest.done.receive
                  end
        @guest = nil
        case outcome
        when .interrupt?, .gone? then raise Aborted.new
        when .timeout?           then raise TimedOut.new
        when .crash?             then raise Error.new(guest.error || "failed")
        end
      end

      # Sends *status* to the client, gives its streams back as they were and closes the connection.
      def finish(status : Int32) : Nil
        return if @finished
        @finished = true
        [@context.stdout, @context.stderr].each { |io| io.flush rescue nil }
        begin
          @socket.write_byte(status.clamp(0, 255).to_u8)
          @socket.flush
        rescue IO::Error
        end
        [@context.stdin, @context.stdout, @context.stderr].each { |io| io.close rescue nil }
        @socket.close rescue nil
      end

      def finished? : Bool
        @finished
      end
    end

    # A request read from a new connection: its JSON and the file descriptors sent with it.
    record Request, socket : UNIXSocket, any : JSON::Any?, fds : Array(Int32)

    # Reads the request on *socket*: one line of JSON, the first bytes carrying any file descriptors.
    def self.read_request(socket : UNIXSocket) : Request
      first = Term.receive_fds(socket, 3) || return Request.new(socket, nil, [] of Int32)
      bytes, fds = first
      text = String.new(bytes)
      unless text.includes?('\n')
        text += socket.gets(chomp: false) || ""
      end
      any = begin
        JSON.parse(text)
      rescue JSON::ParseException
        nil
      end
      Request.new(socket, any, fds)
    rescue IO::Error | Socket::Error
      Request.new(socket, nil, [] of Int32)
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

    # The end of the owner process, or the moment to end after the script.
    class StopMsg < TUI::Msg
    end

    # Panes that run the conchula commands of a script, with a log pane showing what the script prints.
    class Server < TUI::Model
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

      def initialize(layout : TUI::Node, @listener : UNIXServer, @pty : Term::Pty, @log_path : String, *,
                     @script : Process? = nil, @owner : Int64 = 0, scrollback : Int32 = 10_000,
                     border : Style = Style.new.foreground("240"))
        @scrollback = Shell::Scrollback.new(Math.max(scrollback, 1))
        @log = Pager::Model.new(Widgets::Viewport.new(0), "", Pager.renderer(""), rendered: false,
          show_line_numbers: false, line_number_style: Style.new, soft_wrap: true,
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
            slot.on_resize = ->(w : Int32, h : Int32) { pty.resize(Math.max(w, 1), Math.max(h - 1, 1)); nil }
          end
        end
        @panes.on_quit { |leaf, interrupted| quit(leaf, interrupted) }
      end

      def init : TUI::Cmd?
        cmds = [@panes.init, accept, read_log, inbox] of TUI::Cmd?
        if script = @script
          cmds << -> { ScriptDoneMsg.new(script.wait).as(TUI::Msg?) }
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
          @status ? TUI::QUIT : nil
        when ScriptDoneMsg
          @status = msg.status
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

      # Answers the runs that stopped the session; call once the terminal is restored.
      def stopped : Nil
        @slots.each_value(&.close)
        @stoppers.each(&.finish(0))
      end

      # ctrl+c in a pane no guest uses interrupts the script, or ends a session that runs none.
      private def interrupt(msg : TUI::KeyMsg) : TUI::Cmd?
        return nil unless msg.key.to_s == "ctrl+c" && !@panes.pending?
        slot = @panes.focused.try(&.model.as?(Slot))
        return nil if slot.try { |s| s.guest || s.overlay || s.base.is_a?(Widgets::Terminal) }
        if script = @script
          @pty.signal(Signal::INT) || Term.signal_group(script, Signal::INT)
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
        spawn { execute(run) }
        -> {
          socket.read_byte rescue nil
          GoneMsg.new(run).as(TUI::Msg?)
        }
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
      end

      # Gives *guest* the pane it asks for, or the focused one, adding a pane for a name the layout lacks.
      private def claim(guest : Guest) : TUI::Cmd?
        return nil if guest.over?
        name = guest.pane || @panes.focused.try(&.name) || "log"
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

      private def activate(slot : Slot, guest : Guest) : TUI::Cmd?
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
end
