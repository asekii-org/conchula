module Conchula::Widgets
  # An animated activity indicator.
  class Spinner
    # Frames and frame rate of one spinner kind.
    record Kind, frames : Array(String), interval : Time::Span

    KINDS = {
      "line"      => Kind.new(["|", "/", "-", "\\"], 1.second / 10),
      "dot"       => Kind.new(["⣾ ", "⣽ ", "⣻ ", "⢿ ", "⡿ ", "⣟ ", "⣯ ", "⣷ "], 1.second / 10),
      "minidot"   => Kind.new(["⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏"], 1.second / 12),
      "jump"      => Kind.new(["⢄", "⢂", "⢁", "⡁", "⡈", "⡐", "⡠"], 1.second / 10),
      "pulse"     => Kind.new(["█", "▓", "▒", "░"], 1.second / 8),
      "points"    => Kind.new(["∙∙∙", "●∙∙", "∙●∙", "∙∙●"], 1.second / 7),
      "globe"     => Kind.new(["🌍", "🌎", "🌏"], 1.second / 4),
      "moon"      => Kind.new(["🌑", "🌒", "🌓", "🌔", "🌕", "🌖", "🌗", "🌘"], 1.second / 8),
      "monkey"    => Kind.new(["🙈", "🙉", "🙊"], 1.second / 3),
      "meter"     => Kind.new(["▱▱▱", "▰▱▱", "▰▰▱", "▰▰▰", "▰▰▱", "▰▱▱", "▱▱▱"], 1.second / 7),
      "hamburger" => Kind.new(["☱", "☲", "☴", "☲"], 1.second / 3),
      "ellipsis"  => Kind.new(["", ".", "..", "..."], 1.second / 3),
    }

    # The tick advancing a spinner one frame.
    class TickMsg < TUI::Msg
      getter id : UInt64
      getter tag : Int32

      def initialize(@id : UInt64, @tag : Int32)
      end
    end

    @@next_id = 0_u64

    property kind : Kind
    property style : Style = Style.new

    @frame = 0
    @tag = 0
    @id : UInt64

    def initialize(@kind : Kind = KINDS["line"])
      @@next_id += 1
      @id = @@next_id
    end

    # Returns the command that starts the animation.
    def tick : TUI::Cmd
      id, tag = @id, @tag
      TUI.tick(@kind.interval) { TickMsg.new(id, tag).as(TUI::Msg?) }
    end

    def update(msg : TUI::Msg) : TUI::Cmd?
      return nil unless msg.is_a?(TickMsg) && msg.id == @id && msg.tag == @tag
      @frame = (@frame + 1) % @kind.frames.size
      @tag += 1
      tick
    end

    def view : String
      return "(error)" if @frame >= @kind.frames.size
      @style.render(@kind.frames[@frame])
    end
  end
end
