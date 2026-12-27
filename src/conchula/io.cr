module Conchula
  # Exit status for a prompt the user aborted (Ctrl+C).
  STATUS_ABORTED = 130

  # Exit status for a command that ran past `--timeout`.
  STATUS_TIMEOUT = 124

  # Raised to end conchula with a given exit status and no message.
  class Exit < Exception
    getter status : Int32

    def initialize(@status : Int32)
      super("exit #{@status}")
    end
  end

  # Raised when the user aborts a prompt; conchula exits with `STATUS_ABORTED`.
  alias Aborted = TUIUtil::Aborted

  # Raised when a prompt runs past its timeout; conchula prints "timed out" and exits with `STATUS_TIMEOUT`.
  alias TimedOut = TUIUtil::TimedOut

  # Raised for a failure conchula reports on stderr before exiting with status 1.
  alias Error = TUIUtil::Error

  # Reading conchula's standard input.
  module Stdin
    # Returns whether standard input holds nothing to read: it is neither a pipe nor a non-empty file.
    def self.empty?(io : IO::FileDescriptor = Conchula.stdin) : Bool
      info = io.info
      !info.type.pipe? && info.size == 0
    rescue IO::Error | File::Error
      true
    end

    # Returns standard input with surrounding whitespace removed, or nil when it is empty.
    #
    # *single_line* reads only the first line; *strip_ansi* removes escape sequences.
    def self.read(strip_ansi : Bool = false, single_line : Bool = false, io : IO::FileDescriptor = Conchula.stdin) : String?
      return nil if empty?(io)
      text = single_line ? (io.gets(chomp: true) || "") : io.gets_to_end
      text = text.strip
      strip_ansi ? Ansi.strip(text) : text
    end
  end

  # Returns the color profile of standard output.
  def self.stdout_profile : Ansi::Profile
    context.profile
  end

  # Writes *text* to standard output, downsampled to its color profile.
  def self.print(text : String) : Nil
    out = stdout
    out.print(stdout_profile.convert(text))
    out.flush
  end

  # Writes *text* and a newline to standard output, downsampled to its color profile.
  def self.puts(text : String) : Nil
    print(text + "\n")
  end

  # Returns why *error* happened, without the path when the system says it.
  # :nodoc:
  def self.reason(error : Exception) : String
    system = error.os_error.try(&.message.try(&.downcase)) if error.is_a?(IO::Error)
    system || error.message || error.class.name
  end

  # Runs conchula on *argv* in the current context and returns the exit status.
  def self.main(argv : Array(String)) : Int32
    status = app.run(argv, stdout, stderr, context.env)
    status || 0
  rescue ex : Exit
    ex.status
  rescue Aborted
    STATUS_ABORTED
  rescue TimedOut
    stderr.puts "timed out"
    STATUS_TIMEOUT
  rescue ex : Error
    stderr.puts ex.message
    1
  end
end
