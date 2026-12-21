module Gum::Term
  # :nodoc:
  lib LibSpawn
    # Big enough for `posix_spawnattr_t` and `posix_spawn_file_actions_t` on glibc, musl and Darwin.
    alias Opaque = StaticArray(UInt8, 512)

    SETSIGDEF  = 0x04_i16
    SETSIGMASK = 0x08_i16
    {% if flag?(:darwin) %}
      SETSID = 0x0400_i16
    {% else %}
      SETSID = 0x80_i16
    {% end %}

    fun posix_spawnattr_init(attr : Opaque*) : Int32
    fun posix_spawnattr_destroy(attr : Opaque*) : Int32
    fun posix_spawnattr_setflags(attr : Opaque*, flags : Int16) : Int32
    fun posix_spawnattr_setsigdefault(attr : Opaque*, set : LibC::SigsetT*) : Int32
    fun posix_spawnattr_setsigmask(attr : Opaque*, set : LibC::SigsetT*) : Int32
    fun posix_spawn_file_actions_init(actions : Opaque*) : Int32
    fun posix_spawn_file_actions_destroy(actions : Opaque*) : Int32
    fun posix_spawn_file_actions_addopen(actions : Opaque*, fd : Int32, path : UInt8*, flags : Int32, mode : LibC::ModeT) : Int32
    fun posix_spawn_file_actions_adddup2(actions : Opaque*, fd : Int32, new_fd : Int32) : Int32
    fun posix_spawnp(pid : LibC::PidT*, file : UInt8*, actions : Opaque*, attr : Opaque*, argv : UInt8**, envp : UInt8**) : Int32
    fun ttyname(fd : Int32) : UInt8*
  end

  # A process started in a session of its own, so a signal to its group reaches every process it starts.
  class Session
    getter pid : Int64
    @status : Channel(Int32)

    # Starts *argv* in a new session with *tty* (a terminal device path) as its output and error and, with *input*,
    # its input, else `/dev/null`; on Linux *tty* also becomes its controlling terminal. The environment and
    # directory are this process's.
    #
    # Raises `Gum::Error` when *argv*'s program cannot be started.
    def initialize(argv : Array(String), tty : String, *, input : Bool = true)
      attr = uninitialized LibSpawn::Opaque
      actions = uninitialized LibSpawn::Opaque
      LibSpawn.posix_spawnattr_init(pointerof(attr))
      LibSpawn.posix_spawn_file_actions_init(pointerof(actions))
      begin
        all = uninitialized LibC::SigsetT
        none = uninitialized LibC::SigsetT
        LibC.sigfillset(pointerof(all))
        LibC.sigemptyset(pointerof(none))
        LibSpawn.posix_spawnattr_setsigdefault(pointerof(attr), pointerof(all))
        LibSpawn.posix_spawnattr_setsigmask(pointerof(attr), pointerof(none))
        LibSpawn.posix_spawnattr_setflags(pointerof(attr), LibSpawn::SETSID | LibSpawn::SETSIGDEF | LibSpawn::SETSIGMASK)
        if input
          LibSpawn.posix_spawn_file_actions_addopen(pointerof(actions), 0, tty, LibC::O_RDWR, 0)
          LibSpawn.posix_spawn_file_actions_adddup2(pointerof(actions), 0, 1)
        else
          LibSpawn.posix_spawn_file_actions_addopen(pointerof(actions), 1, tty, LibC::O_RDWR, 0)
          LibSpawn.posix_spawn_file_actions_addopen(pointerof(actions), 0, "/dev/null", LibC::O_RDONLY, 0)
        end
        LibSpawn.posix_spawn_file_actions_adddup2(pointerof(actions), 1, 2)
        args = argv.map(&.check_no_null_byte.to_unsafe) << Pointer(UInt8).null
        env = ENV.map { |k, v| "#{k}=#{v}".to_unsafe } << Pointer(UInt8).null
        err = LibSpawn.posix_spawnp(out pid, argv[0], pointerof(actions), pointerof(attr), args.to_unsafe, env.to_unsafe)
        raise Error.new("#{argv[0]}: #{Errno.new(err).message}") unless err == 0
        @pid = pid.to_i64
        @status = Crystal::System::SignalChildHandler.wait(pid)
      ensure
        LibSpawn.posix_spawn_file_actions_destroy(pointerof(actions))
        LibSpawn.posix_spawnattr_destroy(pointerof(attr))
      end
    end

    # Sends *signal* to every process of the session's group; returns false when none is left.
    def signal(signal : Signal) : Bool
      LibC.kill(-@pid.to_i32, signal.value) == 0
    end

    # Waits for the process to end and returns how it ended.
    def wait : Process::Status
      Process::Status.new(system_exit_status: @status.receive)
    end
  end

  # Returns the device path of the terminal *io* is open on, or nil.
  def self.tty_name(io : IO::FileDescriptor) : String?
    ptr = LibSpawn.ttyname(io.fd)
    ptr.null? ? nil : String.new(ptr)
  end
end
