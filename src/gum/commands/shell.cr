module Gum::Commands
  # `gum shell`: runs commands typed on a prompt line and shows their output in a pager above it.
  module Shell
    def self.run(v : CLI::Values) : Nil
      model = Model.new(shell: v.string("shell").presence || ENV["SHELL"]?.presence || "/bin/sh",
        prompt: v.string("prompt"), prompt_style: v.style("prompt."), placeholder: v.string("placeholder"),
        command_style: v.style("command."), status_style: v.style("status."),
        history_path: history_path(v.string("history")), scrollback: v.int("scrollback"),
        match_style: v.style("match."), match_highlight_style: v.style("match-highlight."))
      TUI::Program.new(model, alt_screen: true, mouse: true, drag: true).run
    end

    # Returns the history file *path* names: the default under `$XDG_STATE_HOME` when empty, none for `-`.
    def self.history_path(path : String) : String?
      return nil if path == "-"
      return path unless path.empty?
      state = ENV["XDG_STATE_HOME"]?.presence || Path.home.join(".local", "state").to_s
      File.join(state, "gum", "shell_history")
    end

    # Output of a running command.
    class OutputMsg < TUI::Msg
      getter job : Int32
      getter text : String

      def initialize(@job : Int32, @text : String)
      end
    end

    # The end of a running command.
    class DoneMsg < TUI::Msg
      getter job : Int32
      getter status : Process::Status

      def initialize(@job : Int32, @status : Process::Status)
      end
    end

    # The end of a command that had the whole terminal.
    class ExecDoneMsg < TUI::Msg
      getter? success : Bool

      def initialize(@success : Bool)
      end
    end

    # Output as lines a pager can show: colours kept, other terminal controls dropped, a carriage return starting
    # its line over, and only the last *limit* lines kept.
    class Scrollback
      # A terminal control sequence: CSI, OSC, a character set choice or a two-byte escape.
      SEQUENCE = /\e(?:\[[0-9;:?<>=]*[ -\/]*[@-~]|\][^\a\e]*(?:\a|\e\\)|[()][0-9A-Za-z]|[^\[\]()])/

      getter lines = [] of String
      getter partial = ""
      @pending = ""
      @return = false

      def initialize(@limit : Int32 = 10_000)
      end

      # Adds *chunk*, which may end inside a control sequence.
      def <<(chunk : String) : self
        text = @pending + chunk
        @pending = ""
        if i = text.rindex('\e')
          m = SEQUENCE.match(text, i)
          if m.nil? || m.begin != i
            @pending = text[i..] if text.size - i < 256
            text = text[0, i]
          end
        end
        text = text.gsub(SEQUENCE) { |s| s.starts_with?("\e[") && s.ends_with?('m') ? s : "" }
        segment = String::Builder.new
        text.each_char do |c|
          if @return
            @return = false
            if c != '\n'
              segment = String::Builder.new
              @partial = ""
            end
          end
          case c
          when '\n'
            @partial += segment.to_s
            segment = String::Builder.new
            commit
          when '\r'
            @partial += segment.to_s
            segment = String::Builder.new
            @return = true
          when '\b'
            @partial += segment.to_s
            segment = String::Builder.new
            @partial = @partial[0...-1] unless @partial.empty?
          when '\t', '\e'
            segment << c
          else
            segment << c unless c.ord < 0x20 || c.ord == 0x7f
          end
        end
        @partial += segment.to_s
        self
      end

      # Adds *line* as a line of its own, after the line being written.
      def line(line : String) : Nil
        commit unless @partial.empty?
        @lines << line
        trim
      end

      def clear : Nil
        @lines.clear
        @partial = ""
        @pending = ""
        @return = false
      end

      def text : String
        @partial.empty? ? @lines.join('\n') : (@lines + [@partial]).join('\n')
      end

      private def commit : Nil
        @lines << @partial
        @partial = ""
        trim
      end

      private def trim : Nil
        @lines.shift(@lines.size - @limit) if @lines.size > @limit
      end
    end

    # A command running on a pseudo-terminal.
    class Job
      getter id : Int32
      getter session : Term::Session
      getter pty : Term::Pty
      @buf = Bytes.new(65_536)
      @carry = Bytes.empty

      # Starts *argv* on a pseudo-terminal of *cols* by *rows*.
      #
      # Raises `Gum::Error` when it cannot start.
      def initialize(@id : Int32, argv : Array(String), cols : Int32, rows : Int32)
        @pty = Term::Pty.new(Math.max(cols, 1), Math.max(rows, 1))
        tty = Term.tty_name(@pty.slave) || begin
          @pty.close
          raise Error.new("no name for the pseudo-terminal")
        end
        @session = begin
          Term::Session.new(argv, tty)
        rescue e
          @pty.close
          raise e
        end
        @pty.slave.close
      end

      # Returns the output that arrives within a moment of the next, or nil once the terminal closes.
      def read : String?
        io = @pty.master
        n = begin
          io.read(@buf)
        rescue IO::Error
          0
        end
        return nil if n == 0
        total = n
        io.read_timeout = 15.milliseconds
        begin
          while total < @buf.size - 4096
            m = io.read(@buf[total..])
            break if m == 0
            total += m
          end
        rescue IO::Error
        ensure
          io.read_timeout = nil
        end
        bytes = @carry.empty? ? @buf[0, total] : Bytes.new(@carry.size + total).tap do |b|
          @carry.copy_to(b)
          @buf[0, total].copy_to(b + @carry.size)
        end
        keep = Job.incomplete(bytes)
        @carry = bytes[bytes.size - keep, keep].dup
        String.new(bytes[0, bytes.size - keep]).scrub
      end

      # Sends *text* to the command's input.
      def write(text : String) : Nil
        @pty.master.write(text.to_slice)
        @pty.master.flush
      rescue IO::Error
      end

      def close : Nil
        @pty.close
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
    end

    # The prompt line.
    class Prompt < TUI::Model
      getter field : Widgets::TextInput

      def initialize(@field : Widgets::TextInput)
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        if msg.is_a?(TUI::ResizeMsg)
          @field.width = Math.max(msg.width - Ansi.width(@field.prompt) - 1, 1)
          return nil
        end
        @field.update(msg)
      end

      def view : String
        @field.view
      end

      def focused=(value : Bool) : Nil
        value ? @field.focus : @field.blur
      end
    end

    # The output pager above the prompt line.
    class Model < TUI::Model
      BUILTINS = %w(cd export unset clear history exit quit)

      getter panes : TUI::Panes
      getter output : Pager::Model
      getter scrollback : Scrollback
      getter job : Job?
      getter history = [] of String
      @prompt : Prompt
      @jobs = 0
      # The entry of `#history` the prompt shows while browsing it, and the text typed before.
      @browsing : Int32? = nil
      @draft = ""

      def initialize(*, @shell : String, prompt : String, prompt_style : Style, @placeholder : String,
                     @command_style : Style, @status_style : Style, @history_path : String?, scrollback : Int32,
                     match_style : Style, match_highlight_style : Style)
        @scrollback = Scrollback.new(Math.max(scrollback, 1))
        @output = Pager::Model.new(Widgets::Viewport.new(0), "", Pager.renderer(""), rendered: false,
          show_line_numbers: false, line_number_style: Style.new, soft_wrap: true, match_style: match_style,
          match_highlight_style: match_highlight_style)
        field = Widgets::TextInput.new
        field.prompt = prompt
        field.prompt_style = prompt_style
        field.placeholder = @placeholder
        @prompt = Prompt.new(field)
        @panes = TUI::Panes.new(TUI.column(
          TUI.pane("output", @output, closable: false),
          TUI.pane("prompt", @prompt, TUI::Size.cells(1), closable: false)))
        @panes.focus(@panes["prompt"])
        @panes.on_quit { |leaf, interrupted| pane_quit(leaf, interrupted) }
        load_history
      end

      def init : TUI::Cmd?
        @panes.init
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when OutputMsg
          job = @job
          return nil unless job && job.id == msg.job
          @scrollback << msg.text
          @output.content = @scrollback.text
          read(job)
        when DoneMsg
          finish(msg) if @job.try(&.id) == msg.job
          nil
        when ExecDoneMsg
          status_line(msg.success? ? nil : "failed")
          nil
        when TUI::ResizeMsg
          cmd = @panes.update(msg)
          resize_job
          cmd
        when TUI::KeyMsg
          key(msg) || @panes.update(msg)
        else
          @panes.update(msg)
        end
      end

      def view : String
        @panes.view
      end

      # Runs *line*: a builtin, `!` and a command that gets the whole terminal, or a command whose output the pager
      # shows.
      def submit(line : String) : TUI::Cmd?
        line = line.strip
        return nil if line.empty?
        remember(line)
        @scrollback.line(@command_style.render(@prompt.field.prompt + line))
        refresh
        if line.starts_with?('!')
          rest = line[1..].strip
          return nil if rest.empty?
          return ->{ TUI::ExecMsg.new([@shell, "-c", rest]) { |ok| ExecDoneMsg.new(ok).as(TUI::Msg?) }.as(TUI::Msg?) }
        end
        args = begin
          Process.parse_arguments_posix(line)
        rescue ArgumentError
          [] of String
        end
        if (name = args.first?) && BUILTINS.includes?(name) && plain?(line)
          return builtin(name, args[1..])
        end
        start(line)
      end

      # Handles a key for the prompt line, or returns nil to pass it on.
      private def key(msg : TUI::KeyMsg) : TUI::Cmd?
        return nil if @panes.pending? || @panes.focused.try(&.name) != "prompt"
        field = @prompt.field
        job = @job
        case msg.key.to_s
        when "enter"
          line = field.value
          field.value = ""
          @browsing = nil
          if job
            job.write(line + "\n")
            return true_cmd
          end
          submit(line) || true_cmd
        when "ctrl+c"
          if job
            job.session.signal(Signal::INT)
          else
            field.value = ""
            @browsing = nil
          end
          true_cmd
        when "ctrl+d"
          if job
            job.write("\u0004")
            true_cmd
          elsif field.value.empty?
            TUI::QUIT
          end
        when "ctrl+l"
          @scrollback.clear
          refresh
          true_cmd
        when "up", "down"
          return nil if job
          browse(msg.key.to_s == "up" ? -1 : 1)
          true_cmd
        when "pgup", "pgdown"
          @panes.deliver(@panes["output"], msg) || true_cmd
        when "esc"
          @panes.focus(@panes["output"]) || true_cmd
        end
      end

      # A command that does nothing, which tells `#update` the key is handled.
      private def true_cmd : TUI::Cmd
        ->{ nil.as(TUI::Msg?) }
      end

      private def pane_quit(leaf : TUI::Leaf, interrupted : Bool) : TUI::Cmd?
        @panes.focus(@panes["prompt"])
      end

      private def builtin(name : String, args : Array(String)) : TUI::Cmd?
        case name
        when "exit", "quit"
          return TUI::QUIT
        when "cd"
          target = args.first? || Path.home.to_s
          target = ENV["OLDPWD"]? || Dir.current if target == "-"
          target = Path[target].expand(home: true).to_s
          begin
            old = Dir.current
            Dir.cd(target)
            ENV["OLDPWD"] = old
            ENV["PWD"] = Dir.current
          rescue e : File::Error
            status_line("cd: #{target}: #{e.os_error.try(&.message) || e.message}")
          end
        when "export"
          args.each do |arg|
            key, eq, value = arg.partition('=')
            ENV[key] = value unless eq.empty? || key.empty?
          end
        when "unset"
          args.each { |k| ENV.delete(k) }
        when "clear"
          @scrollback.clear
        when "history"
          @history.each_with_index { |h, i| @scrollback.line("#{(i + 1).to_s.rjust(5)}  #{h}") }
        end
        refresh
        nil
      end

      # Whether *line* is one simple command, which builtins handle themselves.
      private def plain?(line : String) : Bool
        !line.matches?(/[;&|<>`$()]/)
      end

      private def start(line : String) : TUI::Cmd?
        @jobs += 1
        rect = @panes["output"].rect
        job = begin
          Job.new(@jobs, [@shell, "-c", line], rect.width, Math.max(rect.height - 1, 1))
        rescue e : Error
          status_line(e.message)
          return nil
        end
        @job = job
        @prompt.field.placeholder = "input for #{line} (ctrl+c interrupts, ctrl+d ends input)"
        read(job)
      end

      private def read(job : Job) : TUI::Cmd
        id = job.id
        ->{
          text = job.read
          (text ? OutputMsg.new(id, text) : DoneMsg.new(id, job.session.wait)).as(TUI::Msg?)
        }
      end

      private def finish(msg : DoneMsg) : Nil
        @job.try(&.close)
        @job = nil
        @prompt.field.placeholder = @placeholder
        status = msg.status
        note = if status.signal_exit?
                 status.exit_signal?.try(&.to_s.downcase) || "signal"
               elsif (code = status.exit_code?) && code != 0
                 "exit #{code}"
               end
        @scrollback.line("") unless @scrollback.partial.empty?
        status_line(note)
      end

      private def status_line(note : String?) : Nil
        @scrollback.line(@status_style.render(note)) if note
        refresh
      end

      private def refresh : Nil
        @output.content = @scrollback.text
      end

      private def resize_job : Nil
        job = @job || return
        rect = @panes["output"].rect
        job.pty.resize(Math.max(rect.width, 1), Math.max(rect.height - 1, 1))
      end

      private def browse(step : Int32) : Nil
        return if @history.empty?
        field = @prompt.field
        at = @browsing
        if at.nil?
          return if step > 0
          @draft = field.value
          at = @history.size
        end
        at += step
        if at >= @history.size
          @browsing = nil
          field.value = @draft
        else
          at = at.clamp(0, @history.size - 1)
          @browsing = at
          field.value = @history[at]
        end
        field.pos = field.value.size
      end

      private def remember(line : String) : Nil
        return if @history.last? == line
        @history << line
        path = @history_path || return
        Dir.mkdir_p(File.dirname(path))
        File.open(path, "a") { |f| f.puts line }
      rescue File::Error | IO::Error
      end

      private def load_history : Nil
        path = @history_path || return
        return unless File.file?(path)
        @history = File.read_lines(path).reject(&.empty?).last(1000)
      rescue File::Error | IO::Error
      end
    end
  end
end
