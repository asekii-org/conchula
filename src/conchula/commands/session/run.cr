module Conchula::Commands::Session
  # Shows the prompts of one context in a pane of the session.
  class Host
    include TUI::Host

    getter pane : String?
    getter context : Context
    # The guest shown now, if any.
    getter guest : Guest? = nil
    @gone = false

    def initialize(@context : Context, @pane : String?, @inbox : Channel(TUI::Msg))
      @context.host = self
    end

    # Runs *program*'s model in a pane of the session until it quits.
    def run(program : TUIUtil::Program) : Nil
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

    # Makes the prompts to come raise `Aborted`.
    def gone! : Nil
      @gone = true
    end
  end

  # A conchula command a client sent: its arguments and context, and the connection its status goes back on.
  class Run < Host
    getter socket : UNIXSocket
    getter argv : Array(String)
    @finished = false
    @watched : IO? = nil

    # Takes the client's *fds* (stdin, stdout, stderr) for the command.
    def initialize(@socket : UNIXSocket, @argv : Array(String), pane : String?, fds : Array(Int32),
                   vars : Hash(String, String), dir : String?, inbox : Channel(TUI::Msg))
      streams = fds.map { |fd| IO::FileDescriptor.new(handle: Run.own(fd), close_on_finalize: false) }
      super(Context.new(streams[0], streams[1], streams[2], vars, dir), pane, inbox)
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
      super
      @context.stdin.close rescue nil
      @watched.try(&.close) rescue nil
    end

    # Closes *io* once the client is gone, which ends a command waiting on it.
    def watch(io : IO) : Nil
      raise Aborted.new if @gone
      @watched = io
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
end
