require "c/termios"
require "xpty"

module Conchula::Term
  # A pseudo-terminal: programs started with `#spawn` see it as their terminal, and this process reads what they
  # write from it and types into it.
  class Pty
    @pty : Xpty::UnixPty
    @status : Process::Status? = nil
    # Closed once the program has ended and `@status` is set.
    @exited = Channel(Nil).new

    # Opens a pseudo-terminal sized *cols* by *rows*; raises `Conchula::Error` when the system has none left.
    def initialize(cols : Int32, rows : Int32)
      @pty = begin
        Xpty::UnixPty.new(Math.max(cols, 1), Math.max(rows, 1))
      rescue e : IO::Error | RuntimeError
        raise Error.new("could not open pty: #{e.message}")
      end
    end

    # Opens a pseudo-terminal the size of the terminal on *io*, or nil when *io* is no terminal.
    def self.like(io : IO::FileDescriptor) : Pty?
      cols, rows = Term.size(io) || return nil
      new(cols, rows)
    end

    # Returns the side programs write to.
    def slave : IO::FileDescriptor
      @pty.slave
    end

    # Returns the device path of the side programs see, as `tty` prints it.
    def name : String
      @pty.slave_name
    end

    # Starts *argv* in the command's context, with *env* added, in a session of its own with this terminal as its
    # controlling terminal and standard streams; with *input* false its standard input is `/dev/null`.
    #
    # Reads end only after the program has. Wait for it with `#wait`, never on the returned process, and start one
    # program per terminal. Raises `Conchula::Error` and closes the terminal when *argv*'s program cannot be started.
    def spawn(argv : Array(String), env : Hash(String, String)? = nil, *, input : Bool = true) : Process
      # The terminal must be the program's input for it to become the controlling terminal, so a shell between
      # them swaps the input after that.
      argv = ["/bin/sh", "-c", %(exec "$@" </dev/null), "conchula", *argv] unless input
      context = Conchula.context
      vars = context.vars
      vars = (vars || ENV.to_h).merge(env) if env
      command = argv[0]
      unless command.includes?('/')
        command = Process.find_executable(command, (vars || ENV.to_h)["PATH"]?, context.dir || Dir.current) || command
      end
      process = @pty.spawn(command, argv[1..], env: vars, clear_env: !vars.nil?, chdir: context.dir)
      # Linux reports the end of the output as soon as nobody holds the programs' side, though a program that closed
      # its standard streams can still open /dev/tty and write. So it stays open here until the program is gone.
      ::spawn do
        @status = process.wait
      ensure
        release
        @exited.close
      end
      process
    rescue e
      close
      raise e unless e.is_a?(IO::Error | File::Error | RuntimeError)
      raise Error.new("#{argv[0]}: #{e.message}")
    end

    # Waits for the program `#spawn` started and returns how it ended; any number of fibers may wait.
    def wait : Process::Status
      @exited.receive?
      @status || raise Error.new("could not wait for the program")
    end

    # Stops this process's own use of the programs' side, so reads end once the programs are gone.
    def release : Nil
      @pty.close_slave
    end

    # Returns whether the program reads keys itself or hides what is typed, as editors, pagers and password prompts
    # do, instead of leaving lines to the terminal.
    def raw? : Bool
      return false if @pty.closed?
      mode = uninitialized LibC::Termios
      return false unless LibC.tcgetattr(@pty.fd, pointerof(mode)) == 0
      mode.c_lflag & LibC::ICANON == 0 || mode.c_lflag & LibC::ECHO == 0
    end

    # Sends *signal* to the job in the terminal's foreground, as a terminal does for ctrl+c; returns false when
    # there is none.
    def signal(signal : Signal) : Bool
      @pty.signal_foreground(signal)
      true
    rescue IO::Error | RuntimeError
      false
    end

    # :ditto:
    #
    # Signals the group of *process* when the terminal has no foreground job.
    def signal(signal : Signal, process : Process) : Bool
      signal(signal) || Term.signal_group(process, signal)
    end

    # Tells the programs on the terminal that it is now *cols* by *rows*.
    def resize(cols : Int32, rows : Int32) : Nil
      @pty.resize(Math.max(cols, 1), Math.max(rows, 1))
    rescue IO::Error
    end

    # Reads what the programs wrote into *buffer*; returns 0 once the terminal closes.
    def read(buffer : Bytes) : Int32
      @pty.read(buffer)
    rescue IO::Error
      0
    end

    # Types *bytes* into the terminal, as keys pressed on it.
    def write(bytes : Bytes) : Nil
      @pty.write(bytes)
      @pty.flush
    rescue IO::Error
    end

    @buf = Bytes.new(65_536)
    @carry = Bytes.empty

    # Returns the output that arrives within a moment of the next, or nil once the terminal closes.
    # A character cut off at the end waits for the next read.
    def read_text : String?
      n = read(@buf)
      return nil if n == 0
      total = n
      master = @pty.master
      master.read_timeout = 15.milliseconds
      begin
        while total < @buf.size - 4096
          m = master.read(@buf[total..])
          break if m == 0
          total += m
        end
      rescue IO::Error
      ensure
        master.read_timeout = nil unless master.closed?
      end
      bytes = @carry.empty? ? @buf[0, total] : Bytes.new(@carry.size + total).tap do |b|
        @carry.copy_to(b)
        @buf[0, total].copy_to(b + @carry.size)
      end
      keep = Pty.incomplete(bytes)
      @carry = bytes[bytes.size - keep, keep].dup
      String.new(bytes[0, bytes.size - keep]).scrub
    end

    # Returns the bytes `#read_text` holds back for its next call, and forgets them.
    def take_carry : Bytes
      carry = @carry
      @carry = Bytes.empty
      carry
    end

    # Returns how many bytes at the end of *bytes* start a UTF-8 character that has not ended.
    def self.incomplete(bytes : Bytes) : Int32
      back = 1
      while back <= Math.min(3, bytes.size)
        b = bytes[bytes.size - back]
        if b & 0xC0 != 0x80
          need = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1
          return need > back ? back : 0
        end
        back += 1
      end
      0
    end

    def close : Nil
      @pty.close unless @pty.closed?
    rescue IO::Error
    end
  end

  # Sends *signal* to *process* and every process of its group; returns false when none is left.
  def self.signal_group(process : Process, signal : Signal) : Bool
    LibC.kill(-process.pid.to_i32, signal.value) == 0
  end

  # Returns the exit code a shell would report for *status*: 128 plus the signal's number when a signal ended it.
  def self.exit_code(status : Process::Status) : Int32
    status.exit_code? || 128 + (status.exit_signal?.try(&.value) || 0)
  end
end
