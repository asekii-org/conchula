module Gum::Commands
  # `gum spin`: shows a spinner while a command runs and exits with its status.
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

    # Sent when the command has exited.
    class FinishMsg < TUI::Msg
    end

    def self.run(v : CLI::Values) : Nil
      out_tty = STDOUT.tty?
      err_tty = STDERR.tty?
      show_output = v.bool("show-output")
      show_stdout = v.bool("show-stdout")
      show_stderr = v.bool("show-stderr")

      spinner = Widgets::Spinner.new(Widgets::Spinner::KINDS[v.string("spinner")])
      spinner.style = v.style("spinner.")
      result = Run.new
      model = Model.new(spinner, result, v.strings("command"),
        title: v.style("title.").render(v.string("title")),
        align: v.string("align"),
        show_stdout: (show_output || show_stdout) && out_tty,
        show_stderr: (show_output || show_stderr) && err_tty,
        tty: err_tty, out_tty: out_tty,
        padding: CLI.spacing(v.string("padding")))
      begin
        TUI::Program.new(model, timeout: v.duration("timeout"), input: false).run
      rescue ex : Aborted | TimedOut
        result.process.try { |p| p.signal(Signal::INT) rescue nil }
        raise ex
      end

      if error = result.error
        STDERR.puts error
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
        STDOUT.print output
      elsif v.bool("show-error")
        STDOUT.print result.both.to_s
      end
      STDOUT.flush
      raise Exit.new(result.status) unless result.status == 0
    end

    # Starts *argv*, capturing its output through pseudo-terminals when stdout is a terminal.
    def self.execute(argv : Array(String), result : Run, capture : Bool) : Nil
      unless capture
        process = begin
          Process.new(argv[0], argv[1..], input: Process::Redirect::Inherit,
            output: Process::Redirect::Inherit, error: Process::Redirect::Inherit)
        rescue IO::Error | File::Error
          result.status = 1
          return
        end
        result.process = process
        result.status = exit_code(process.wait)
        return
      end

      out_pty = Term::Pty.like(STDOUT) || raise Error.new("inappropriate ioctl for device")
      err_pty = Term::Pty.like(STDERR) || begin
        out_pty.close
        raise Error.new("inappropriate ioctl for device")
      end
      begin
        process = Process.new(argv[0], argv[1..], input: Process::Redirect::Inherit,
          output: out_pty.slave, error: err_pty.slave)
        result.process = process
        out_pty.slave.close
        err_pty.slave.close
        done = Channel(Nil).new(2)
        {% for pair in [{"out_pty", "stdout"}, {"err_pty", "stderr"}] %}
          spawn do
            copy({{pair[0].id}}.master, result.{{pair[1].id}}, result.both)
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

    private def self.copy(from : IO, to : IO, both : IO) : Nil
      buf = Bytes.new(4096)
      loop do
        n = begin
          from.read(buf)
        rescue IO::Error
          0
        end
        break if n == 0
        to.write(buf[0, n])
        both.write(buf[0, n])
      end
    end

    private def self.exit_code(status : Process::Status) : Int32
      code = status.exit_code? || -1
      code == -1 ? 1 : code
    end

    # The spinner line and, when asked, the live output below it.
    class Model < TUI::Model
      @quitting = false

      def initialize(@spinner : Widgets::Spinner, @result : Run, @command : Array(String), *,
                     @title : String, @align : String, @show_stdout : Bool, @show_stderr : Bool,
                     @tty : Bool, @out_tty : Bool, @padding : {Int32, Int32, Int32, Int32})
      end

      def init : TUI::Cmd?
        result, command, capture = @result, @command, @out_tty
        start = ->{
          begin
            Spin.execute(command, result, capture)
          rescue ex : File::NotFoundError | IO::Error | Error
            result.error = command_error(command, ex)
          end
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
          io << @result.stderr.to_s if @show_stderr
          io << @result.stdout.to_s if @show_stdout
        end
        header = @align == "left" ? "#{@spinner.view} #{@title}" : "#{@title} #{@spinner.view}"
        Style.new.padding(*@padding).render(header, "", output)
      end

      private def command_error(command : Array(String), ex : Exception) : String
        case ex
        when File::NotFoundError
          "exec: #{CLI.go_quote(command[0])}: executable file not found in $PATH"
        else
          ex.message || ex.class.name
        end
      end
    end
  end
end
