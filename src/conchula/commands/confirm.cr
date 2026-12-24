module Conchula::Commands
  # `conchula confirm`: asks a yes/no question and exits 0 for yes, 1 for no.
  module Confirm
    def self.run(v : CLI::Values) : Nil
      if line = Stdin.read(single_line: true)
        raise Exit.new(1) unless line.in?("yes", "y")
        return
      end

      model = Model.new(
        prompt: v.string("prompt"),
        affirmative: v.string("affirmative"),
        negative: v.string("negative"),
        default: v.bool("default"),
        show_help: v.bool("show-help"),
        prompt_style: v.style("prompt."),
        selected_style: v.style("selected."),
        unselected_style: v.style("unselected."),
        padding: CLI.spacing(v.string("padding")),
      )
      begin
        TUI::Program.new(model, timeout: v.duration("timeout"), mouse: v.bool("mouse")).run
      rescue TimedOut
      end

      if v.bool("show-output")
        Conchula.stdout.puts "#{model.prompt} #{model.confirmation? ? model.affirmative : model.negative}"
      end
      raise Exit.new(1) unless model.confirmation?
    end

    # The two-button prompt.
    class Model < TUI::Model
      getter prompt : String
      getter affirmative : String
      getter negative : String
      getter? confirmation : Bool

      @quitting = false
      @clicks = TUI::ClickTracker.new

      def initialize(*, @prompt : String, @affirmative : String, @negative : String, default : Bool,
                     @show_help : Bool, @prompt_style : Style, @selected_style : Style,
                     @unselected_style : Style, @padding : {Int32, Int32, Int32, Int32})
        @confirmation = default
        @abort = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "cancel")
        @quit = Widgets::Binding.new(%w(esc), "esc", "quit")
        @no = Widgets::Binding.new(%w(n N q), "n", @negative)
        @yes = Widgets::Binding.new(%w(y Y), "y", @affirmative)
        @toggle = Widgets::Binding.new(%w(left h ctrl+n shift+tab right l ctrl+p tab), "←→", "toggle")
        @submit = Widgets::Binding.new(%w(enter), "enter", "submit")
        @help = Widgets::Help.new
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when TUI::MouseMsg
          button = button_at(msg.x, msg.y)
          return nil unless @clicks.click?(msg, button)
          @confirmation = button == 0
          @quitting = true
          return TUI::QUIT
        when @abort
          @confirmation = false
          return TUI::INTERRUPT
        when @quit, @no
          @confirmation = false
          @quitting = true
          return TUI::QUIT
        when @toggle
          @confirmation = !@confirmation unless @negative.empty?
        when @submit
          @quitting = true
          return TUI::QUIT
        when @yes
          @quitting = true
          @confirmation = true
          return TUI::QUIT
        end
        nil
      end

      def view : String
        return "" if @quitting
        parts = [prompt_block, Conchula.join_horizontal(Pos::LEFT, buttons.map { |style, text| style.render(text) })]
        if @show_help
          parts << ""
          parts << @help.short_view([@toggle, @submit, @yes, @no])
        end
        Style.new.padding(*@padding).render(Conchula.join_vertical(Pos::LEFT, parts))
      end

      private def prompt_block : String
        @prompt_style.render(@prompt) + "\n"
      end

      # The affirmative button, then the negative one unless its text is empty.
      private def buttons : Array({Style, String})
        on, off = @selected_style, @unselected_style
        on, off = off, on unless @confirmation
        buttons = [{on, @affirmative}]
        buttons << {off, @negative} unless @negative.empty?
        buttons
      end

      # The margins around a button aren't part of it.
      private def button_at(x : Int32, y : Int32) : Int32?
        top = @padding[0] + Style.lines(prompt_block)[0].size
        left = @padding[3]
        buttons.each_with_index do |(style, text), i|
          lines, width = Style.lines(style.render(text))
          rows = (top + style.margin_top)...(top + lines.size - style.margin_bottom)
          cols = (left + style.margin_left)...(left + width - style.margin_right)
          return i if rows.includes?(y) && cols.includes?(x)
          left += width
        end
        nil
      end
    end
  end
end
