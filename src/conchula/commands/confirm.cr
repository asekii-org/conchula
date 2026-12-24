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
        TUI::Program.new(model, timeout: v.duration("timeout"), mouse: v.bool("mouse"), hover: true).run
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

      def initialize(*, @prompt : String, @affirmative : String, @negative : String, default : Bool,
                     @show_help : Bool, @prompt_style : Style, selected_style : Style,
                     unselected_style : Style, padding : {Int32, Int32, Int32, Int32})
        @frame = Frame.new(padding)
        @confirmation = default
        texts = @negative.empty? ? [@affirmative] : [@affirmative, @negative]
        @buttons = Widgets::ButtonRow.new(texts, Widgets::Button::Styles.new(normal: unselected_style, focused: selected_style))
        @buttons.focus = choice
        @abort = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "cancel")
        @quit = Widgets::Binding.new(%w(esc), "esc", "quit")
        @no = Widgets::Binding.new(%w(n N q), "n", @negative)
        @yes = Widgets::Binding.new(%w(y Y), "y", @affirmative)
        @toggle = Widgets::Binding.new(%w(left h ctrl+n shift+tab right l ctrl+p tab), "←→", "toggle")
        @submit = Widgets::Binding.new(%w(enter shift+enter), "enter", "submit")
        @help = Widgets::Help.new
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when TUI::MouseMsg
          return nil unless button = @buttons.update(msg.at(msg.x - @frame.left, msg.y - buttons_top))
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
          @buttons.focus = choice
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
        parts = [prompt_block, @buttons.view]
        @frame.render(parts, (@help.short_view([@toggle, @submit, @yes, @no]) if @show_help))
      end

      def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
        return Tesserula::PointerShape::Default if @quitting
        @buttons.button_at(x - @frame.left, y - buttons_top) ? Tesserula::PointerShape::Pointer : Tesserula::PointerShape::Default
      end

      private def prompt_block : String
        @prompt_style.render(@prompt) + "\n"
      end

      # The index of the button that stands for the answer, or nil when there is no such button.
      private def choice : Int32?
        return 0 if @confirmation
        @negative.empty? ? nil : 1
      end

      private def buttons_top : Int32
        @frame.top + Style.lines(prompt_block)[0].size
      end
    end
  end
end
