module Conchula
  # The standard streams, environment and working directory a conchula command runs with: the process's own, or those
  # a session client handed to the server.
  class Context
    getter stdin : IO::FileDescriptor
    getter stdout : IO::FileDescriptor
    getter stderr : IO::FileDescriptor
    # The environment, or nil for the process's own.
    getter vars : Hash(String, String)?
    # The working directory, or nil for the process's own.
    getter dir : String?
    # Where programs run instead of on the terminal.
    property host : TUI::Host? = nil
    # The session pane the command draws in, or nil outside a session.
    property pane : String? = nil
    # Keys to press in place of others, from `--map`.
    property key_map = TUI::KeyMap.new

    def initialize(@stdin : IO::FileDescriptor, @stdout : IO::FileDescriptor, @stderr : IO::FileDescriptor,
                   @vars : Hash(String, String)? = nil, @dir : String? = nil)
    end

    # The context of the process itself.
    PROCESS = new(STDIN, STDOUT, STDERR)

    # Returns the environment.
    def env : Hash(String, String)
      @vars || ENV.to_h
    end

    # Returns the environment variable *key*, or nil when it is not set; see `Env.fetch`.
    def []?(key : String) : String?
      Env.fetch(@vars || ENV, key)
    end

    # Returns the user's shell from `SHELL`, or `/bin/sh` when it is not set.
    def shell : String
      self["SHELL"]?.presence || "/bin/sh"
    end

    # Returns *path* made absolute against the working directory.
    def path(path : String) : String
      File.expand_path(path, @dir || Dir.current)
    end

    # Returns the color profile of standard output.
    getter profile : Ansi::Profile { Ansi::Profile.detect(@stdout, env) }

    # Starts *argv* in this context, found on the context's `PATH`; `Process::Redirect::Inherit` stands for the
    # context's own stream.
    def process(argv : Array(String), *, input : Process::Stdio = Process::Redirect::Inherit,
                output : Process::Stdio = Process::Redirect::Inherit,
                error : Process::Stdio = Process::Redirect::Inherit) : Process
      command = argv[0]
      if (vars = @vars) && !command.includes?('/')
        command = Process.find_executable(command, vars["PATH"]?, @dir || Dir.current) || command
      end
      Process.new(command, argv[1..], env: @vars, clear_env: !@vars.nil?, chdir: @dir,
        input: input == Process::Redirect::Inherit ? @stdin : input,
        output: output == Process::Redirect::Inherit ? @stdout : output,
        error: error == Process::Redirect::Inherit ? @stderr : error)
    end
  end

  # Returns the context of the running command.
  def self.context : Context
    Fiber.current.conchula_context || Context::PROCESS
  end

  # Runs the block with *context* as the current fiber's context.
  def self.with_context(context : Context, &)
    fiber = Fiber.current
    before = fiber.conchula_context
    fiber.conchula_context = context
    begin
      yield
    ensure
      fiber.conchula_context = before
    end
  end

  # Returns the running command's standard input.
  def self.stdin : IO::FileDescriptor
    context.stdin
  end

  # Returns the running command's standard output.
  def self.stdout : IO::FileDescriptor
    context.stdout
  end

  # Returns the running command's standard error.
  def self.stderr : IO::FileDescriptor
    context.stderr
  end
end

class Fiber
  # :nodoc:
  property conchula_context : Conchula::Context? = nil
end
