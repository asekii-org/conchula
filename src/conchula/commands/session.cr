require "socket"
require "./session/layout"
require "./session/guest"
require "./session/messages"
require "./session/slot"
require "./session/run"
require "./session/events"
require "./session/server"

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
        raise e
      end
      model = Server.new(layout, listener, pty, log, script: script, scrollback: v.int("scrollback"),
        border: v.style("border."))
      begin
        TUI::Program.new(model, alt_screen: true, mouse: true, drag: true, hover: true, self_ending: true).run
      ensure
        model.stopped
        listener.close
        File.delete?(path)
        Term.signal_group(script, Signal::HUP) unless model.status
        pty.close
      end
      text = model.scrollback.text
      STDOUT.puts text unless text.empty?
      status = model.status
      code = status.try { |s| Term.exit_code(s) } || 130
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
                        "--scrollback", v.int("scrollback").to_s] + v.style_args("border.") +
                       v.strings("map").flat_map { |entry| ["--map", entry] },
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

    # `conchula session emit`: hands an event to the commands listening in the session.
    def self.emit(v : CLI::Values) : Nil
      name = event_name(v.string("name"))
      data = v.string("data")
      raise Error.new("an event's data must be one line") if data.each_char.any?(&.in?('\n', '\r'))
      socket = connect
      begin
        socket.puts({t: "emit", name: name, data: data}.to_json)
        socket.flush
        raise Error.new("the session ended") unless socket.gets
      rescue IO::Error
        raise Error.new("the session ended")
      ensure
        socket.close rescue nil
      end
    end

    # `conchula session events`: prints events as they come, one line each.
    def self.events(v : CLI::Values) : Nil
      names = v.strings("names").map { |name| event_name(name) }
      count = v.int("count")
      raise Error.new("--count must not be negative") if count < 0
      span = v.duration("timeout")
      deadline = Time.instant + span if span > Time::Span.zero
      socket = connect
      Conchula.context.host.as?(Run).try(&.watch(socket))
      begin
        socket.puts({t: "events", names: names, count: count}.to_json)
        socket.flush
        print_events(socket, count, deadline)
      ensure
        socket.close rescue nil
      end
    end

    private def self.print_events(socket : UNIXSocket, count : Int32, deadline : Time::Instant?) : Nil
      seen = 0
      until count > 0 && seen == count
        line = begin
          if deadline
            left = deadline - Time.instant
            raise TimedOut.new if left <= Time::Span.zero
            socket.read_timeout = left
          end
          socket.gets
        rescue IO::TimeoutError
          raise TimedOut.new
        rescue IO::Error
          # Closed on this side by `Run#gone!`: nobody is left to tell.
          raise Aborted.new if socket.closed?
        end
        raise Error.new("the session ended, or events came faster than they were read") unless line
        event = JSON.parse(line)
        name, data = event["name"].as_s, event["data"].as_s
        begin
          Conchula.stdout.puts(data.empty? ? name : "#{name} #{data}")
          Conchula.stdout.flush
        rescue IO::Error
          return
        end
        seen += 1
      end
    end

    private def self.event_name(name : String) : String
      raise Error.new("an event's name must be one word") if name.empty? || name.each_char.any? { |char| char.whitespace? || char.control? }
      name
    end

    # Commands of a session run in its server, so the variable is the client's, not the process's.
    private def self.connect : UNIXSocket
      path = Env.fetch(Conchula.context.env, "CONCHULA_SESSION").presence ||
             raise Error.new("no session: CONCHULA_SESSION is not set")
      UNIXSocket.new(path)
    rescue Socket::Error
      raise Error.new("the session ended")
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
        TUI::Program.new(model, output: tty, alt_screen: true, mouse: true, drag: true, hover: true).run
      ensure
        model.stopped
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
  end
end
