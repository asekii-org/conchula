module Conchula
  CLI.declare Input, "Prompt for some input",
    cli_only: %w[strip-ansi] do
    key_map
    flag "placeholder", :string, "Placeholder value", default: "Type something...", env: true
    flag "prompt", :string, "Prompt to display", default: "> ", env: true
    styles "prompt."
    styles "placeholder.", {"foreground" => "240"}
    styles "cursor.", {"foreground" => "212"}
    flag "cursor.mode", :string, "Cursor mode", default: "blink", env: true, choices: %w(blink hide static)
    flag "value", :string, "Initial value (can also be passed via stdin)", default: ""
    flag "char-limit", :int, "Maximum value length (0 for no limit)", default: "400"
    flag "width", :int, "Input width (0 for terminal width)", default: "0", env: true
    flag "password", :bool, "Mask input characters", default: "false"
    flag "show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: true
    flag "header", :string, "Header value", default: "", env: true
    styles "header.", {"foreground" => "240"}
    flag "timeout", :duration, "Timeout until input aborts", default: "0s", env: true
    flag "mouse", :bool, "Place the cursor with a click", default: "false", env: true
    flag "strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true
    padding

    # Returns the line the user types, or nil when they leave with esc.
    #
    # Raises `Aborted` on ctrl+c, `TimedOut` after *timeout*, and `Error` when there is no terminal.
    #
    # ```
    # name = Conchula.input(placeholder: "Name", char_limit: 40)
    # ```
    def input : String?
      Commands::Input.ask(settings)
    end
  end
end

module Conchula::Commands
  # `conchula input`: prompts for one line of text and prints it.
  module Input
    SUBMIT = Widgets::Binding.new(%w(enter shift+enter), "enter", "submit")

    def self.run(v : CLI::Values) : Nil
      settings = Settings.new(v)
      value = settings.value
      value = Stdin.read(strip_ansi: v.bool("strip-ansi")) || "" if value.empty?
      text = ask(settings, value) || raise Error.new("not submitted")
      Conchula.stdout.puts text
    end

    # Returns the submitted line, or nil when the user left with esc.
    def self.ask(settings : Settings, value : String = settings.value) : String?
      cursor = Widgets::Cursor.new(Widgets::Cursor::Mode.named(settings.cursor_mode))
      settings.cursor_style.foreground.try { |color| cursor.style = Style.new.foreground(color) }

      input = Widgets::TextInput.new(cursor)
      input.char_limit = settings.char_limit
      input.value = value unless value.empty?
      input.prompt = settings.prompt
      input.placeholder = settings.placeholder
      input.prompt_style = settings.prompt_style
      input.placeholder_style = settings.placeholder_style
      input.width = settings.width
      if settings.password?
        input.echo_mode = Widgets::TextInput::EchoMode::Password
        input.echo_character = '•'
      end

      model = Model.new(input,
        header: settings.header,
        header_style: settings.header_style,
        padding: settings.padding,
        auto_width: settings.width < 1,
        show_help: settings.show_help?)
      TUI::Program.new(model, timeout: settings.timeout, mouse: settings.mouse?, hover: true).run
      input.value if model.submitted?
    end

    # The text field with an optional header and help line.
    class Model < TUI::Model
      getter? submitted = false

      @quitting = false
      @help = Widgets::Help.new
      @clicks = TUI::ClickTracker.new

      def initialize(@input : Widgets::TextInput, *, header : String, header_style : Style,
                     padding : {Int32, Int32, Int32, Int32}, @auto_width : Bool, @show_help : Bool)
        @frame = Frame.new(padding, header, header_style)
      end

      def init : TUI::Cmd?
        @input.focus
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when TUI::ResizeMsg
          if @auto_width
            # A width below one would mean no limit.
            @input.width = Math.max(1, msg.width - 1 - UnicodeWidth.of(@input.prompt) - @frame.width)
          end
        when TUI::MouseMsg
          return nil unless @clicks.click?(msg, msg.y == @frame.top ? msg.y : nil)
          return @input.move_to(msg.x - @frame.left)
        when TUI::KeyMsg
          case msg.key.to_s
          when "ctrl+c"
            @quitting = true
            return TUI::INTERRUPT
          when "esc"
            @quitting = true
            return TUI::QUIT
          when "enter", "shift+enter"
            @quitting = true
            @submitted = true
            return TUI::QUIT
          end
        end
        @input.update(msg)
      end

      def view : String
        return "" if @quitting
        @frame.render([@input.view], (@help.short_view([SUBMIT]) if @show_help))
      end

      def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
        !@quitting && y == @frame.top ? Tesserula::PointerShape::Text : Tesserula::PointerShape::Default
      end
    end
  end
end
