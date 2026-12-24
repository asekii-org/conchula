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
        TUI::Program.new(model, timeout: v.duration("timeout")).run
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
        on, off = @selected_style, @unselected_style
        on, off = off, on unless @confirmation
        aff = on.render(@affirmative)
        neg = @negative.empty? ? "" : off.render(@negative)
        parts = [@prompt_style.render(@prompt) + "\n", Conchula.join_horizontal(Pos::LEFT, [aff, neg])]
        if @show_help
          parts << ""
          parts << @help.short_view([@toggle, @submit, @yes, @no])
        end
        Style.new.padding(*@padding).render(Conchula.join_vertical(Pos::LEFT, parts))
      end
    end
  end
end
