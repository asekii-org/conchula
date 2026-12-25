module Conchula
  module Commands
    module Shell
      # Runs lines in the user's shell, one process each, and carries the
      # directory, environment, functions and aliases from one to the next.
      #
      # :nodoc:
      class Interpreter
        STARTUP_LIMIT = 5.seconds
        # Belong to the process, not to the session.
        TRANSIENT = %w(_ SHLVL TERM)

        getter dialect : Dialect
        property dir : String
        getter vars : Hash(String, String)
        # Names of the aliases, functions and builtins of the shell.
        getter words : Array(String) = [] of String

        @home : String? = nil
        @state : String? = nil
        @runs = {} of Int32 => String
        @states = 0
        # The newest run whose state was taken over.
        @latest = 0
        @notice : String? = nil
        @ready : Channel(Nil)? = nil
        @startup : Process? = nil
        @closed = false

        def initialize(@program : String, @dir : String, @vars : Hash(String, String))
          @dialect = Dialect.of(@program)
        end

        # Returns *outer* with the session's directory and environment.
        def context(outer : Context) : Context
          context = Context.new(outer.stdin, outer.stdout, outer.stderr, @vars, @dir)
          context.pane = outer.pane
          context
        end

        # Starts to run the startup files of the shell in the background.
        def load : Nil
          return if @ready || @state
          return unless home = home?
          state = new_state(home)
          return unless argv = @dialect.startup(@program, home, state)
          ready = @ready = Channel(Nil).new
          outer = Conchula.context
          spawn do
            loaded = false
            Conchula.with_context(context(outer)) { start_up(argv) }
            loaded = adopt(state, dir: false) unless @closed
          rescue Error | IO::Error | File::Error
            # The shell still runs lines, without the user's aliases.
          ensure
            @notice = "startup files of #{File.basename(@program)} did not finish: no aliases or functions from them" unless loaded
            ready.close
          end
        end

        # Returns an interpreter that starts from the directory, variables, aliases and functions of this one.
        # Close it separately.
        def fork : Interpreter
          copy = Interpreter.new(@program, @dir, @vars.dup)
          @state.try { |state| copy.inherit(state, @words) }
          copy
        end

        # Copies *state*, since the interpreter it comes from deletes it. Without a copy `#load` runs the startup files.
        protected def inherit(state : String, words : Array(String)) : Nil
          return unless home = home?
          own = new_state(home)
          Dir.each_child(state) { |name| FileUtils.cp(File.join(state, name), File.join(own, name)) }
          @state = own
          @words = words.dup
        rescue File::Error
          @state = nil
        end

        # Returns the command for *line*, run as *id*, once the startup files ran.
        def argv(id : Int32, line : String) : Array(String)
          @ready.try(&.receive?)
          home = home?
          return @dialect.line(@program, "", "", "", line) if home.nil?
          prior = @state ||= new_state(home)
          state = @runs[id] = new_state(home)
          @dialect.line(@program, home, prior, state, line)
        end

        # Returns once, after `#argv`, what went wrong with the startup files.
        def take_notice : String?
          notice = @notice
          @notice = nil
          notice
        end

        # Takes over the state that the line run as *id* left, unless a line
        # started after it already left its own.
        def finish(id : Int32) : Nil
          return unless state = @runs.delete(id)
          @latest = id if id > @latest && adopt(state)
          prune if @runs.empty?
        end

        # Deletes the saved state and ends an unfinished startup.
        def close : Nil
          return if @closed
          @closed = true
          stop_startup
          @home.try { |home| FileUtils.rm_rf(home) }
        end

        # The private directory of the saved state, made at first use; nil when
        # the shell keeps none or it cannot be made.
        private def home? : String?
          return if @closed || !@dialect.stateful?
          @home ||= make_home
        end

        private def make_home : String?
          base = ENV["XDG_RUNTIME_DIR"]?.presence
          base = Dir.tempdir unless base && File::Info.writable?(base)
          home = File.join(base, "conchula-shell-#{Random::Secure.hex(8)}")
          Dir.mkdir(home, 0o700)
          home
        rescue File::Error
          nil
        end

        private def new_state(home : String) : String
          path = File.join(home, (@states += 1).to_s)
          Dir.mkdir(path, 0o700)
          path
        end

        # Startup files may ask questions or start jobs, so they get a terminal
        # of their own and a time limit.
        private def start_up(argv : Array(String)) : Nil
          pty = Term::Pty.new(80, 24)
          process = @startup = pty.spawn(argv)
          spawn { while pty.read_text; end }
          done = Channel(Nil).new
          spawn do
            process.wait
            done.close
          end
          select
          when done.receive?
          when timeout(STARTUP_LIMIT)
            stop_startup
            done.receive?
          end
          @startup = nil
        ensure
          pty.try(&.close)
        end

        private def stop_startup : Nil
          @startup.try(&.signal(Signal::KILL))
        rescue RuntimeError
          # Already gone.
        end

        # The environment is written last, so an empty file means that the line
        # replaced or killed its shell: the state before it stays. Returns
        # whether there was a state to take over.
        private def adopt(state : String, *, dir : Bool = true) : Bool
          env = File.join(state, "env")
          return false unless File.exists?(env)
          entries = File.read(env)
          return false if entries.empty?
          vars = {} of String => String
          entries.split('\0', remove_empty: true) do |entry|
            name, equals, value = entry.partition('=')
            vars[name] = value unless equals.empty? || TRANSIENT.includes?(name)
          end
          TRANSIENT.each { |name| @vars[name]?.try { |value| vars[name] = value } }
          @vars = vars
          @state = state
          adopt_words(state)
          dir ? adopt_dir(state) : (vars["PWD"] = @dir)
          true
        end

        private def adopt_words(state : String) : Nil
          path = File.join(state, "words")
          @words = File.read_lines(path).reject(&.empty?).uniq! if File.exists?(path)
        end

        private def adopt_dir(state : String) : Nil
          path = File.join(state, "dir")
          return unless File.exists?(path)
          current, _, rest = File.read(path).partition('\0')
          return if current.empty?
          until Dir.exists?(current) || current == "/"
            current = File.dirname(current)
          end
          @dir = @vars["PWD"] = current
          previous = rest.partition('\0').first
          @vars["OLDPWD"] = previous unless previous.empty?
        end

        private def prune : Nil
          return unless home = @home
          Dir.each_child(home) do |name|
            path = File.join(home, name)
            next if path == @state || !name.to_i?
            FileUtils.rm_rf(path)
          end
        end
      end
    end
  end
end
