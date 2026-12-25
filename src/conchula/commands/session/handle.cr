module Conchula
  # The session a block of `Conchula.session` works with.
  #
  # Its methods raise `Aborted` once the session has ended.
  class Session
    # Work a session does in the background.
    class Task(T)
      @done = Channel(Nil).new

      # :nodoc:
      def initialize(@outcome : Commands::Spin::Outcome(T))
      end

      # :nodoc:
      def run : Nil
        @outcome.run
      ensure
        @done.close
      end

      # Waits for the block and returns its value, or raises the exception that ended it.
      def value : T
        @done.receive?
        @outcome.value
      end
    end

    @writing = Mutex.new
    # The programs running now, each on a terminal of its own.
    @programs = {} of Process => Term::Pty

    # :nodoc:
    def initialize(@server : Commands::Session::Server, @path : String, @pty : Term::Pty)
      @output = @pty.slave
      IO::FileDescriptor.set_blocking(@output.fd, false)
      @server.on_log_resize = ->(cols : Int32, rows : Int32) { @programs.each_value(&.resize(cols, rows)); nil }
    end

    # Runs the block with its prompts in the pane *name* and returns the block's value.
    #
    # Without a *name*, prompts go to the pane that has the focus. A name the
    # layout doesn't have opens a pane for as long as the prompt runs, and a
    # pane in use shows the prompt once it is free.
    #
    # ```
    # size = session.pane("menu") { Conchula.choose(%w[S M L]) }
    # ```
    def pane(name : String? = nil, & : -> T) : T forall T
      context = Context.new(STDIN, @output, @output)
      host = @server.host(context, name)
      begin
        Conchula.with_context(context) { yield }
      ensure
        @server.leave(host)
      end
    end

    # Runs the block in the background, with its prompts in the pane *name*, and returns its `Task`.
    #
    # The session doesn't wait for its tasks: a prompt still open when the block
    # of the session ends raises `Aborted` in its task.
    #
    # ```
    # size = session.spawn("left") { Conchula.choose(%w[S M L]) }
    # color = session.spawn("right") { Conchula.choose(%w[red blue]) }
    # {size.value, color.value}
    # ```
    def spawn(name : String? = nil, &block : -> T) : Task(T) forall T
      # A block that always raises binds no T, so the type is taken from the call.
      task = Task(typeof(block.call)).new(Commands::Spin::Outcome(typeof(block.call)).new(-> { pane(name) { block.call } }))
      ::spawn { task.run }
      task
    end

    # Writes *values* to the log pane, each on a line of its own.
    #
    # Use it instead of the top-level `puts`, which would draw over the panes.
    def puts(*values) : Nil
      write(String.build { |io| values.empty? ? io.puts : values.each { |value| io.puts value } })
    end

    # Writes *values* to the log pane.
    def print(*values) : Nil
      write(values.join)
    end

    # Runs a program with its output in the log pane and returns its exit status.
    #
    # The `conchula` commands the program runs show in the panes of the session.
    # The program gets no input. The status is 127 when there is no such program.
    def run(command : String, args : Enumerable(String) = [] of String) : Int32
      raise Aborted.new if @server.ended?
      pty = Term::Pty.like(@output) || Term::Pty.new(80, 24)
      process = pty.spawn([command] + args.to_a, Env.session(@path, pty.name), input: false)
      @programs[process] = pty
      begin
        copied = Channel(Nil).new
        ::spawn do
          copy(pty)
        ensure
          copied.close
        end
        status = process.wait
        # A program it left in the background can hold the terminal open.
        select
        when copied.receive?
        when timeout(200.milliseconds)
        end
        Term.exit_code(status)
      ensure
        @programs.delete(process)
        pty.close
      end
    end

    # Sends the event *name* to everyone listening in the session, shell scripts included.
    #
    # Raises `Error` unless *name* is one word and *data* one line.
    def emit(name : String, data : String = "") : Nil
      raise Aborted.new if @server.ended?
      @server.emit(Commands::Session.event_name(name), Commands::Session.event_data(data))
    end

    # Yields the name and data of each event called one of *names*, or of every event without *names*.
    #
    # Returns after *count* events, and otherwise goes on until the block breaks.
    # Raises `TimedOut` when *timeout* passes first.
    #
    # ```
    # session.events("size", "color", count: 2) do |name, data|
    #   session.puts "#{name}: #{data}"
    # end
    # ```
    def events(*names, count : Int32? = nil, timeout : Time::Span? = nil, & : String, String ->) : Nil
      raise ArgumentError.new("count must not be negative") if count && count < 0
      raise Aborted.new if @server.ended?
      return if count == 0
      # A splat restricted to String would refuse a call without names.
      wanted = [] of String
      names.each { |name| wanted << Commands::Session.event_name(name) }
      deadline = timeout.try { |span| Time.instant + span }
      ours, theirs = UNIXSocket.pair
      begin
        @server.listen(theirs, wanted, count || 0)
        whole = Commands::Session.each_event(ours, count || 0, deadline) { |name, data| yield name, data }
        return if whole
        raise @server.ended? ? Aborted.new : Error.new("events came faster than they were read")
      ensure
        ours.close
        theirs.close
      end
    end

    # :nodoc:
    #
    # Ends the output and hangs up the programs still running.
    def close : Nil
      @programs.each_key { |process| Term.signal_group(process, Signal::HUP) }
      @pty.release
    end

    private def write(text : String) : Nil
      @writing.synchronize do
        @output.print text
        @output.flush
      end
    rescue IO::Error
      raise Aborted.new
    end

    # Copies what the program on *pty* writes to the log, whose terminal adds the carriage returns again.
    private def copy(pty : Term::Pty) : Nil
      held = false
      while text = pty.read_text
        text = "\r#{text}" if held
        held = text.ends_with?('\r')
        write(text.rchop('\r').gsub("\r\n", "\n")) if held
        write(text.gsub("\r\n", "\n")) unless held
      end
      write("\r") if held
    rescue Aborted
    end
  end
end
