module Gum::TUI
  # An event delivered to `Model#update`.
  abstract class Msg
  end

  # A key the user pressed.
  class KeyMsg < Msg
    getter key : Key

    def initialize(@key : Key)
    end

    def to_s(io : IO) : Nil
      @key.to_s(io)
    end
  end

  # Text pasted with bracketed paste.
  class PasteMsg < Msg
    getter text : String

    def initialize(@text : String)
    end
  end

  # A mouse button press or release, a wheel turn, or a move with a button held, at a cell counted from 0; sent
  # when the program tracks the mouse.
  class MouseMsg < Msg
    enum Button
      None
      Left
      Middle
      Right
      WheelUp
      WheelDown
      WheelLeft
      WheelRight
    end

    getter button : Button
    getter x : Int32
    getter y : Int32
    getter? release : Bool
    getter? shift : Bool
    getter? alt : Bool
    getter? ctrl : Bool
    # Whether the pointer moved with `#button` held, reported only when the program tracks drags.
    getter? motion : Bool

    def initialize(@button : Button, @x : Int32, @y : Int32, *, @release = false, @shift = false, @alt = false,
                   @ctrl = false, @motion = false)
    end

    # Returns whether the wheel turned.
    def wheel? : Bool
      button.wheel_up? || button.wheel_down? || button.wheel_left? || button.wheel_right?
    end
  end

  # The terminal's size, sent at start and on every resize.
  class ResizeMsg < Msg
    getter width : Int32
    getter height : Int32

    def initialize(@width : Int32, @height : Int32)
    end
  end

  # :nodoc:
  class QuitMsg < Msg
  end

  # :nodoc:
  class InterruptMsg < Msg
  end

  # :nodoc:
  class TimeoutMsg < Msg
  end

  # A deferred computation the program runs in its own fiber; its message, if any, goes to `Model#update`.
  alias Cmd = Proc(Msg?)

  # Asks the program to hand the terminal to *argv* and to send `#callback`'s message when it exits.
  #
  # *callback* receives whether the process exited successfully.
  class ExecMsg < Msg
    getter argv : Array(String)
    getter callback : Proc(Bool, Msg?)

    def initialize(@argv : Array(String), &@callback : Bool -> Msg?)
    end
  end

  # Ends the program normally.
  QUIT = ->{ QuitMsg.new.as(Msg?) }

  # Ends the program as aborted; `Program#run` raises `Gum::Aborted`.
  INTERRUPT = ->{ InterruptMsg.new.as(Msg?) }

  # Returns a command that runs every one of *cmds*.
  def self.batch(cmds : Enumerable(Cmd?)) : Cmd?
    list = cmds.compact
    return nil if list.empty?
    return list.first if list.size == 1
    ->{ BatchMsg.new(list).as(Msg?) }
  end

  # :ditto:
  def self.batch(*cmds : Cmd?) : Cmd?
    batch(cmds.to_a)
  end

  # Returns a command that sends the message *block* builds after *span*.
  def self.tick(span : Time::Span, &block : -> Msg?) : Cmd
    ->{
      sleep span
      block.call
    }
  end

  # :nodoc:
  class BatchMsg < Msg
    getter cmds : Array(Cmd)

    def initialize(@cmds : Array(Cmd))
    end
  end

  # An interactive component: state updated by messages and drawn as text.
  abstract class Model
    # Returns the command to run at start.
    def init : Cmd?
      nil
    end

    # Updates the state for *msg* and returns a command to run, if any.
    abstract def update(msg : Msg) : Cmd?

    # Returns the current frame.
    abstract def view : String

    # Tells the model whether it gets the keys; a `Panes` calls it when focus moves.
    def focused=(value : Bool) : Nil
    end
  end

  # Runs a `Model` on the terminal: reads keys, redraws inline on *output* and stops on `QUIT`.
  #
  # `#run` raises `Gum::Aborted` on `INTERRUPT` or SIGINT and `Gum::TimedOut` when *timeout* elapses.
  class Program
    getter model : Model

    @channel = Channel(Msg).new(64)
    @done = false
    @tty : IO::FileDescriptor? = nil

    MOUSE_ON  = "\e[?1000h\e[?1006h"
    MOUSE_OFF = "\e[?1006l\e[?1000l"
    DRAG_ON   = "\e[?1002h\e[?1006h"
    DRAG_OFF  = "\e[?1006l\e[?1002l"

    # *mouse* reports button presses and the wheel as `MouseMsg`, and *drag* adds moves with a button held; the
    # terminal then selects text only with shift held.
    def initialize(@model : Model, *, @timeout : Time::Span = Time::Span.zero, @output : IO::FileDescriptor = STDERR,
                   @alt_screen : Bool = false, @input : Bool = true, @mouse : Bool = false, @drag : Bool = false)
    end

    # Sends *msg* to the model from another fiber.
    def send(msg : Msg) : Nil
      @channel.send(msg) unless @done
    end

    # Runs the model until it quits. Inside a session (`GUM_SESSION` names its socket) the model runs in the pane
    # `GUM_PANE` names, or the focused one, instead of on the terminal.
    def run : Nil
      if @input && (path = ENV["GUM_SESSION"]?.presence) &&
         (remote = Remote.connect(path, ENV["GUM_PANE"]?.presence, @mouse))
        return run_remote(remote)
      end
      @tty = tty = @input ? Term.open_input : nil
      renderer = Renderer.new(@output, alt_screen: @alt_screen)
      reason = nil
      begin
        tty.try(&.raw!)
        renderer.start
        @output << (@drag ? DRAG_ON : MOUSE_ON) if @mouse && tty
        Signal::WINCH.trap { send_size(@tty) }
        Signal::INT.trap { @channel.send(InterruptMsg.new) }
        Signal::TERM.trap { @channel.send(InterruptMsg.new) }
        spawn_reader(tty) if tty
        start_timeout
        send_size(tty)
        execute(@model.init)
        renderer.render(@model.view)
        reason = loop_messages(renderer)
      ensure
        @done = true
        Signal::WINCH.reset
        Signal::INT.reset
        Signal::TERM.reset
        @output << (@drag ? DRAG_OFF : MOUSE_OFF) if @mouse && tty
        renderer.stop(reason == :quit ? @model.view : "")
        @tty.try do |t|
          next if t.closed?
          t.cooked!
          t.close
        end
      end
      case reason
      when :interrupt then raise Aborted.new
      when :timeout   then raise TimedOut.new
      end
    end

    private def run_remote(remote : Remote) : Nil
      reason = nil
      begin
        Signal::INT.trap { @channel.send(InterruptMsg.new) }
        Signal::TERM.trap { @channel.send(InterruptMsg.new) }
        start_timeout
        @channel.send(remote.size)
        spawn do
          while msg = remote.receive
            break if @done
            @channel.send(msg)
          end
          # A server that goes away ends the program as aborted.
          @channel.send(InterruptMsg.new) unless @done
        end
        execute(@model.init)
        remote.render(@model.view)
        reason = loop_messages(remote)
      ensure
        @done = true
        Signal::INT.reset
        Signal::TERM.reset
        remote.close
      end
      case reason
      when :interrupt then raise Aborted.new
      when :timeout   then raise TimedOut.new
      end
    end

    private def start_timeout : Nil
      return unless @timeout > Time::Span.zero
      span = @timeout
      spawn do
        sleep span
        @channel.send(TimeoutMsg.new) unless @done
      end
    end

    private def loop_messages(renderer : Renderer | Remote) : Symbol
      loop do
        msg = @channel.receive
        case msg
        when QuitMsg      then return :quit
        when InterruptMsg then return :interrupt
        when TimeoutMsg   then return :timeout
        when BatchMsg
          msg.cmds.each { |c| execute(c) }
          next
        when ExecMsg
          msg = exec(msg, renderer) || next
        end
        cmd = @model.update(msg)
        return :quit if cmd == QUIT
        return :interrupt if cmd == INTERRUPT
        execute(cmd)
        renderer.render(@model.view)
      end
    end

    # A pane of a session has no terminal to hand over.
    private def exec(msg : ExecMsg, remote : Remote) : Msg?
      msg.callback.call(false)
    end

    # Releases the terminal, runs the process in the foreground, then takes the terminal back.
    private def exec(msg : ExecMsg, renderer : Renderer) : Msg?
      renderer.stop("")
      @tty.try do |t|
        t.cooked!
        t.close
      end
      success = begin
        status = Process.run(msg.argv[0], msg.argv[1..], input: Process::Redirect::Inherit,
          output: Process::Redirect::Inherit, error: Process::Redirect::Inherit)
        status.success?
      rescue IO::Error | File::Error
        false
      end
      if @input
        @tty = tty = Term.open_input
        tty.try(&.raw!)
        spawn_reader(tty) if tty
      end
      renderer.start
      renderer.render(@model.view)
      msg.callback.call(success)
    end

    private def execute(cmd : Cmd?) : Nil
      return unless cmd
      if cmd == QUIT
        @channel.send(QuitMsg.new)
        return
      end
      if cmd == INTERRUPT
        @channel.send(InterruptMsg.new)
        return
      end
      spawn do
        msg = cmd.call
        @channel.send(msg) if msg && !@done
      end
    end

    private def send_size(tty : IO::FileDescriptor?) : Nil
      size = Term.size(@output) || tty.try { |t| Term.size(t) } || {80, 24}
      @channel.send(ResizeMsg.new(size[0], size[1])) unless @done
    end

    private def spawn_reader(tty : IO::FileDescriptor) : Nil
      spawn do
        parser = InputParser.new
        buf = Bytes.new(4096)
        until @done || tty.closed?
          n = begin
            tty.read(buf)
          rescue IO::Error
            0
          end
          break if n == 0
          parser.feed(buf[0, n]).each { |m| @channel.send(m) unless @done }
        end
      end
    end
  end
end
