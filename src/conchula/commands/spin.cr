module Conchula
  CLI.declare Spin, "Display spinner while running a command", cli_only: %w[show-output show-error show-stdout show-stderr] do
    key_map
    arg("command", :strings, "Command to run")
    flag("show-output", :bool, "Show or pipe output of command during execution (shows both STDOUT and STDERR)", default: "false", env: true)
    flag("show-error", :bool, "Show output of command only if the command fails", default: "false", env: true)
    flag("show-stdout", :bool, "Show STDOUT output", default: "false", env: true)
    flag("show-stderr", :bool, "Show STDERR errput", default: "false", env: true)
    flag("spinner", :string, "Spinner type", short: 's', default: "dot", env: true, type_name: "spinner",
      choices: %w(line dot minidot jump pulse points globe moon monkey meter hamburger))
    styles("spinner.", {"foreground" => "212"})
    flag("title", :string, "Text to display to user while spinning", default: "Loading...", env: true)
    styles("title.")
    flag("align", :string, "Alignment of spinner with regard to the title", short: 'a', default: "left", env: true, type_name: "align",
      choices: %w(left right))
    flag("timeout", :duration, "Timeout until spin command aborts", default: "0s", env: true)
    padding

    # Shows a spinner while the block runs and returns the block's value.
    #
    # ```
    # rows = Conchula.spin(title: "Loading rows") { fetch_rows }
    # ```
    #
    # An exception from the block is raised to the caller. Raises `Aborted` on
    # ctrl+c and `TimedOut` after *timeout*; the block's fiber can't be stopped
    # then and goes on in the background. The spinner only moves while the block
    # waits or yields.
    def spin(&block : -> T) : T forall T
      Commands::Spin.value(settings, block)
    end
  end
end

module Conchula::Commands
  # `conchula spin`: shows a spinner while a command or a block runs.
  module Spin
    # What the command wrote and how it ended.
    class Run
      getter stdout = IO::Memory.new
      getter stderr = IO::Memory.new
      getter both = IO::Memory.new
      property status = 0
      property error : String? = nil
      property process : Process? = nil
    end

    # Sent when the work has ended.
    class FinishMsg < TUI::Msg
    end

    # What a block returned or raised.
    class Outcome(T)
      @value : T? = nil
      @error : Exception? = nil

      def initialize(@work : -> T)
      end

      def run : Nil
        @value = @work.call
      rescue ex
        @error = ex
      end

      def value : T
        @error.try { |ex| raise ex }
        # A block that always raises has no value to cast.
        {% if T == NoReturn %}
          raise "unreachable"
        {% else %}
          @value.as(T)
        {% end %}
      end
    end

    # Runs a command under the spinner and exits with its status.
    def self.run(v : CLI::Values) : Nil
      command = v.strings("command")
      capture = Conchula.stdout.tty?
      show_output = v.bool("show-output")
      show_stdout = v.bool("show-stdout")
      show_stderr = v.bool("show-stderr")

      result = Run.new
      show(Settings.new(v), result, show_stdout: show_output || show_stdout, show_stderr: show_output || show_stderr) do
        execute(command, result, capture)
      rescue ex : File::NotFoundError | IO::Error | Error
        result.error = command_error(command, ex)
      end

      if error = result.error
        Conchula.stderr.puts error
        raise Exit.new(1)
      end
      if result.status == 0
        output = if show_output || (show_stdout && show_stderr)
                   result.both.to_s
                 elsif show_stdout
                   result.stdout.to_s
                 elsif show_stderr
                   result.stderr.to_s
                 else
                   ""
                 end
        Conchula.stdout.print output
      elsif v.bool("show-error")
        Conchula.stdout.print result.both.to_s
      end
      Conchula.stdout.flush
      raise Exit.new(result.status) unless result.status == 0
    end

    # Runs *work* under the spinner and returns what it returns.
    def self.value(settings : Settings, work : Proc)
      outcome = Outcome(typeof(work.call)).new(work)
      show(settings, Run.new) { outcome.run }
      outcome.value
    end

    # Shows the spinner until *work* ends, with the output collected in *result* below it when asked.
    private def self.show(settings : Settings, result : Run, *, show_stdout = false, show_stderr = false,
                          &work : ->) : Nil
      out_tty = Conchula.stdout.tty?
      err_tty = Conchula.stderr.tty?
      spinner = Widgets::Spinner.new(Widgets::Spinner::KINDS[settings.spinner])
      spinner.style = settings.spinner_style
      model = Model.new(spinner, result, work,
        title: settings.title_style.render(settings.title),
        align: settings.align,
        show_stdout: show_stdout && out_tty,
        show_stderr: show_stderr && err_tty,
        tty: err_tty,
        padding: settings.padding)
      # Keys reach the spinner only to be mapped; without a map, ctrl+c stays a signal and typing stays for the shell.
      TUI::Program.new(model, timeout: settings.timeout, input: !Conchula.context.key_map.empty?,
        self_ending: true).run
    rescue ex : Aborted | TimedOut
      result.process.try { |p| p.signal(Signal::INT) rescue nil }
      raise ex
    end

    # Starts *argv*, capturing its output through pseudo-terminals when stdout is a terminal.
    def self.execute(argv : Array(String), result : Run, capture : Bool) : Nil
      unless capture
        process = Conchula.context.process(argv)
        result.process = process
        result.status = exit_code(process.wait)
        return
      end

      out_pty = Term::Pty.like(Conchula.stdout) || raise Error.new("inappropriate ioctl for device")
      err_pty = Term::Pty.like(Conchula.stderr) || begin
        out_pty.close
        raise Error.new("inappropriate ioctl for device")
      end
      begin
        process = Conchula.context.process(argv, output: out_pty.slave, error: err_pty.slave)
        result.process = process
        out_pty.release
        err_pty.release
        done = Channel(Nil).new(2)
        {% for pair in [{"out_pty", "stdout"}, {"err_pty", "stderr"}] %}
          spawn do
            copy({{pair[0].id}}, result.{{pair[1].id}}, result.both)
            done.send(nil)
          end
        {% end %}
        status = process.wait
        2.times { done.receive }
        result.status = exit_code(status)
      ensure
        out_pty.close
        err_pty.close
      end
    end

    private def self.copy(from : Term::Pty, to : IO, both : IO) : Nil
      buf = Bytes.new(4096)
      loop do
        n = from.read(buf)
        break if n == 0
        to.write(buf[0, n])
        both.write(buf[0, n])
      end
    end

    private def self.exit_code(status : Process::Status) : Int32
      code = status.exit_code? || -1
      code == -1 ? 1 : code
    end

    private def self.command_error(command : Array(String), ex : Exception) : String
      case ex
      when File::NotFoundError
        "exec: #{GoFmt.quote(command[0])}: executable file not found in $PATH"
      else
        ex.message || ex.class.name
      end
    end

    # The spinner line and, when asked, the live output below it.
    class Model < TUI::Model
      @quitting = false

      def initialize(@spinner : Widgets::Spinner, @result : Run, @work : ->, *,
                     @title : String, @align : String, @show_stdout : Bool, @show_stderr : Bool,
                     @tty : Bool, @padding : {Int32, Int32, Int32, Int32})
      end

      def init : TUI::Cmd?
        work = @work
        start = -> {
          work.call
          FinishMsg.new.as(TUI::Msg?)
        }
        TUI.batch(@spinner.tick, start)
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when FinishMsg
          @quitting = true
          return TUI::QUIT
        when TUI::KeyMsg
          if msg.key.to_s == "ctrl+c"
            @result.process.try { |p| p.signal(Signal::INT) rescue nil }
            return TUI::INTERRUPT
          end
        end
        @spinner.update(msg)
      end

      def view : String
        return "" if @quitting
        return @title unless @tty
        output = String.build do |io|
          io << @result.stderr if @show_stderr
          io << @result.stdout if @show_stdout
        end
        header = @align == "left" ? "#{@spinner.view} #{@title}" : "#{@title} #{@spinner.view}"
        Style.new.padding(*@padding).render(header, "", output)
      end
    end
  end
end
