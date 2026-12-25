module Conchula
  CLI.declare Confirm, "Ask a user to confirm an action", cli_only: %w[show-output] do
    key_map
    flag "default", :bool, "Default confirmation action", default: "true"
    flag "show-output", :bool, "Print prompt and chosen action to output", default: "false"
    flag "affirmative", :string, "The title of the affirmative action", default: "Yes"
    flag "negative", :string, "The title of the negative action", default: "No"
    arg "prompt", :string, "Prompt to display.", default: "Are you sure?"
    styles "prompt.", {"margin" => "0 0 0 1", "foreground" => "#7571F9", "bold" => "true"}
    styles "selected.", {"background" => "212", "foreground" => "230", "padding" => "0 3", "margin" => "0 1"}
    styles "unselected.", {"background" => "235", "foreground" => "254", "padding" => "0 3", "margin" => "0 1"}
    flag "show-help", :bool, "Show help key binds", default: "true", negatable: true, env: true
    flag "timeout", :duration, "Timeout until confirm returns selected value or default if provided", default: "0s", env: true
    flag "mouse", :bool, "Answer with a click on a button", default: "false", env: true
    padding

    # Returns whether the user answers *prompt* with yes; false when they leave with esc. After *timeout*, returns the
    # answer in focus, which is *default* unless they moved.
    #
    # Raises `Aborted` on ctrl+c and `Error` when there is no terminal.
    #
    # ```
    # deploy if Conchula.confirm("Deploy?", default: false, timeout: 30.seconds)
    # ```
    def confirm(prompt : String = "Are you sure?") : Bool
      Commands::Confirm.ask(prompt, settings)
    end
  end
end

module Conchula::Commands
  # `conchula confirm`: asks a yes/no question and exits 0 for yes, 1 for no.
  module Confirm
    def self.run(v : CLI::Values) : Nil
      if line = Stdin.read(single_line: true)
        raise Exit.new(1) unless line.in?("yes", "y")
        return
      end

      prompt = v.string("prompt")
      settings = Settings.new(v)
      confirmed = ask(prompt, settings)
      Conchula.stdout.puts "#{prompt} #{confirmed ? settings.affirmative : settings.negative}" if v.bool("show-output")
      raise Exit.new(1) unless confirmed
    end

    # Returns whether the user answers *prompt* with yes. The answer in focus counts when the time is up.
    def self.ask(prompt : String, settings : Settings) : Bool
      model = Model.new(
        prompt: prompt,
        affirmative: settings.affirmative,
        negative: settings.negative,
        default: settings.default?,
        show_help: settings.show_help?,
        prompt_style: settings.prompt_style,
        selected_style: settings.selected_style,
        unselected_style: settings.unselected_style,
        padding: settings.padding,
      )
      begin
        TUI::Program.new(model, timeout: settings.timeout, mouse: settings.mouse?, hover: true).run
      rescue TimedOut
      end
      model.confirmation?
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
