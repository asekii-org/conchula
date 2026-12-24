module Conchula::Commands::Shell
  # Asks `Splits` for another shell beside the one that sends it.
  class SplitMsg < TUI::Msg
    getter axis : TUI::Axis

    def initialize(@axis : TUI::Axis)
    end
  end

  # Shows one or more shells side by side, each with its own directory, variables, output and running command.
  #
  # `ctrl+space` then `s` or `v` splits the focused shell. The other pane keys reach the panes inside the focused
  # shell first where both could take them.
  class Splits < TUI::Model
    HELP = [
      {"ctrl+space v", "split right"},
      {"ctrl+space s", "split down"},
      {"ctrl+space h/j/k/l", "go to the shell that way"},
      {"ctrl+space o", "go to the next shell"},
      {"ctrl+space H/J/K/L", "move the divider"},
      {"ctrl+space z", "zoom the shell"},
      {"ctrl+space x", "close the shell"},
    ]

    # The keys that act on the shells rather than inside one, once there are several.
    OUTER_KEYS = %w(h l left right o O tab shift+tab H L z x)

    # The keys that act inside a shell while it has a pane that way.
    SHARED_KEYS = {"j" => 1, "J" => 1, "down" => 1, "k" => -1, "K" => -1, "up" => -1}

    getter panes : TUI::Panes

    @prefix : TUI::KeyMsg?
    # The shell marked while the prefix is held.
    @held : Model? = nil
    @shells : Array(Model)
    @opened = 1

    def initialize(shell : Model)
      @shells = [shell]
      @panes = TUI::Panes.new(TUI.pane("shell 1", shell))
      @panes.touching = shell.framed?
    end

    def init : TUI::Cmd?
      @panes.init
    end

    # Returns the shell the keys go to.
    def shell? : Model?
      @panes.focused.try(&.model.as?(Model))
    end

    # Ends what every open shell keeps between commands.
    def close : Nil
      @shells.each(&.close)
      @shells.clear
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      cmd = case msg
            when TUI::KeyMsg  then key(msg)
            when TUI::PaneMsg then pane(msg)
            when TUI::MouseMsg
              # A press can move the focus off the marked shell.
              release if msg.press?
              @panes.update(msg)
            when TUI::PasteMsg
              release
              @panes.update(msg)
            else @panes.update(msg)
            end
      reap
      cmd
    end

    def view : String
      @panes.view
    end

    def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
      @panes.pointer_shape(x, y)
    end

    private def pane(msg : TUI::PaneMsg) : TUI::Cmd?
      request = msg.msg
      return @panes.update(msg) unless request.is_a?(SplitMsg)
      @panes.leaves.find { |leaf| leaf.id == msg.pane }.try { |leaf| split(leaf, request.axis) }
    end

    private def key(msg : TUI::KeyMsg) : TUI::Cmd?
      unless prefix = @prefix
        return @panes.update(msg) unless msg.key.to_s == TUI::Panes::PREFIX
        hold(msg)
        return
      end
      release
      return unless leaf = @panes.focused
      case name = msg.key.to_s
      when "esc" then nil
      when "v"   then split(leaf, TUI::Axis::Row)
      when "s"   then split(leaf, TUI::Axis::Column)
      else
        if outer?(name)
          return if name == "x" && shell?.try(&.refuse_close?)
          TUI.batch(@panes.update(prefix), @panes.update(msg))
        else
          TUI.batch(@panes.deliver(leaf, prefix), @panes.deliver(leaf, msg))
        end
      end
    end

    private HELD = Style.new.foreground("212")

    # Shows the keys that can follow and marks the shell they act on.
    private def hold(prefix : TUI::KeyMsg) : Nil
      @prefix = prefix
      return unless shell = shell?
      inner = shell.panes.prefix_keys
      outer = @panes.prefix_keys
      keys = (inner | outer).select { |key| (outer?(key) ? outer : inner).includes?(key) }
      keys.delete("x") if shell.busy?
      @panes.hint = [{"v", "split right"}, {"s", "split down"}] + TUI::Panes.hints(keys)
      shell.highlight = HELD
      @held = shell
    end

    private def release : Nil
      @prefix = nil
      @panes.hint = nil
      @held.try(&.highlight=(nil))
      @held = nil
    end

    private def outer?(name : String) : Bool
      return false if @panes.leaves.size < 2
      return true if OUTER_KEYS.includes?(name)
      return false unless direction = SHARED_KEYS[name]?
      !inner_neighbour?(direction)
    end

    # Whether the focused shell has a pane of its own below (1) or above (-1) its focused one.
    private def inner_neighbour?(direction : Int32) : Bool
      return false unless inner = shell?.try(&.panes)
      return false unless from = inner.focused.try(&.rect)
      inner.visible.any? do |leaf|
        direction > 0 ? leaf.rect.y >= from.bottom : leaf.rect.bottom <= from.y
      end
    end

    private def split(leaf : TUI::Leaf, axis : TUI::Axis) : TUI::Cmd?
      return unless from = leaf.model.as?(Model)
      shell = from.fork
      @shells << shell
      @opened += 1
      pane = TUI.pane("shell #{@opened}", shell)
      unzoom = @panes.zoomed = false
      added = @panes.add(pane, leaf, axis)
      TUI.batch(unzoom, added, @panes.focus(pane))
    end

    # Closes the shells whose pane is gone.
    private def reap : Nil
      open = @panes.leaves.map(&.model)
      @shells.reject! do |shell|
        next false if open.any?(&.same?(shell))
        shell.close
        true
      end
    end
  end
end
