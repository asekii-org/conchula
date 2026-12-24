module Conchula::Commands
  # `conchula input`: prompts for one line of text and prints it.
  module Input
    SUBMIT = Widgets::Binding.new(%w(enter shift+enter), "enter", "submit")

    def self.run(v : CLI::Values) : Nil
      value = v.string("value")
      value = Stdin.read(strip_ansi: v.bool("strip-ansi")) || "" if value.empty?

      cursor_style = v.style("cursor.")
      cursor = Widgets::Cursor.new(Widgets::Cursor::Mode.named(v.string("cursor.mode")))
      cursor_style.foreground.try { |c| cursor.style = Style.new.foreground(c) }
      input = Widgets::TextInput.new(cursor)
      input.char_limit = v.int("char-limit")
      input.value = value unless value.empty?
      input.prompt = v.string("prompt")
      input.placeholder = v.string("placeholder")
      input.prompt_style = v.style("prompt.")
      input.placeholder_style = v.style("placeholder.")
      input.width = v.int("width")
      if v.bool("password")
        input.echo_mode = Widgets::TextInput::EchoMode::Password
        input.echo_character = '•'
      end

      model = Model.new(input,
        header: v.string("header"), header_style: v.style("header."),
        padding: CLI.spacing(v.string("padding")), auto_width: v.int("width") < 1,
        show_help: v.bool("show-help"))
      TUI::Program.new(model, timeout: v.duration("timeout"), mouse: v.bool("mouse"), hover: true).run
      raise Error.new("not submitted") unless model.submitted?
      Conchula.stdout.puts input.value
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
