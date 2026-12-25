module Conchula
  CLI.declare Write, "Prompt for long-form text",
    cli_only: %w[strip-ansi] do
    key_map
    flag "width", :int, "Text area width (0 for terminal width)", default: "0", env: true
    flag "height", :int, "Text area height", default: "5", env: true
    flag "header", :string, "Header value", default: "", env: true
    flag "placeholder", :string, "Placeholder value", default: "Write something...", env: true
    flag "prompt", :string, "Prompt to display", default: "┃ ", env: true
    flag "show-cursor-line", :bool, "Show cursor line", default: "false", env: true
    flag "show-line-numbers", :bool, "Show line numbers", default: "false", env: true
    flag "value", :string, "Initial value (can be passed via stdin)", default: "", env: true
    flag "char-limit", :int, "Maximum value length (0 for no limit)", default: "0"
    flag "max-lines", :int, "Maximum number of lines (0 for no limit)", default: "0"
    flag "show-help", :bool, "Show help key binds", default: "true", negatable: true, env: true
    flag "cursor.mode", :string, "Cursor mode", default: "blink", env: true, choices: %w(blink hide static)
    flag "timeout", :duration, "Timeout until write returns entered text", default: "0s", env: true
    flag "mouse", :bool, "Place the cursor and select with the mouse and scroll with the wheel", default: "false", env: true
    flag "strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true
    styles "base."
    styles "cursor-line-number.", {"foreground" => "7"}
    styles "cursor-line."
    styles "cursor.", {"foreground" => "212"}
    styles "end-of-buffer.", {"foreground" => "0"}
    styles "line-number.", {"foreground" => "7"}
    styles "header.", {"foreground" => "240"}
    styles "placeholder.", {"foreground" => "240"}
    styles "prompt.", {"foreground" => "7"}
    padding

    # Returns the text the user writes, or nil when they leave with esc.
    #
    # Raises `Aborted` on ctrl+c, `TimedOut` after *timeout*, and `Error` when there is no terminal.
    #
    # ```
    # body = Conchula.write(header: "Release notes", height: 10)
    # ```
    def write : String?
      Commands::Write.ask(settings)
    end
  end
end

module Conchula::Commands
  # `conchula write`: prompts for multi-line text and prints it.
  module Write
    PLUS_LINE_EDITORS = %w(vi vim nvim nano emacs kak gedit)

    def self.run(v : CLI::Values) : Nil
      settings = Settings.new(v)
      value = settings.value
      input = Stdin.read(strip_ansi: v.bool("strip-ansi"))
      value = input.delete('\r') if input && !input.empty? && value.empty?
      text = ask(settings, value) || raise Error.new("not submitted")
      Conchula.stdout.puts text
    end

    # Returns the submitted text, or nil when the user left with esc.
    def self.ask(settings : Settings, value : String = settings.value) : String?
      cursor = Widgets::Cursor.new(Widgets::Cursor::Mode.named(settings.cursor_mode))
      settings.cursor_style.foreground.try { |color| cursor.style = Style.new.foreground(color) }

      area = Widgets::TextArea.new(cursor)
      area.prompt = settings.prompt
      area.placeholder = settings.placeholder
      area.show_line_numbers = settings.show_line_numbers?
      area.char_limit = settings.char_limit
      area.max_height = settings.max_lines
      area.styles = Widgets::TextArea::Styles.new(
        base: settings.base_style,
        text: Style.new,
        placeholder: settings.placeholder_style,
        cursor_line: settings.cursor_line_style,
        cursor_line_number: settings.cursor_line_number_style,
        end_of_buffer: settings.end_of_buffer_style,
        line_number: settings.line_number_style,
        prompt: settings.prompt_style)
      area.insert_newline = NewLine.binding
      top, right, bottom, left = settings.padding
      area.width = Math.max(0, settings.width - left - right)
      area.height = Math.max(0, settings.height - top - bottom)
      area.value = value

      model = Model.new(area,
        header: settings.header,
        header_style: settings.header_style,
        auto_width: settings.width < 1,
        show_help: settings.show_help?,
        padding: settings.padding)
      TUI::Program.new(model, timeout: settings.timeout, mouse: settings.mouse?, hover: true, drag: true).run
      area.value if model.submitted?
    end

    # Returns the command line opening *path* in `$EDITOR` (or nano) at *line*, at the end of the line.
    def self.editor_command(path : String, line : Int32) : Array(String)
      fields = Conchula.context["EDITOR"]?.try(&.split) || [] of String
      editor = fields.first? || "nano"
      argv = [editor] + (fields[1..]? || [] of String)
      name = File.basename(editor)
      line = Math.max(1, line)
      append_path = true
      if PLUS_LINE_EDITORS.includes?(name)
        argv << "+#{line}"
      elsif name == "code"
        argv << "--goto" << "#{path}:#{line}"
        append_path = false
      elsif name == "hx"
        argv << "#{path}:#{line}"
        append_path = false
      end
      argv << "+norm! $" if name.in?("vim", "nvim")
      argv << path if append_path
      argv
    end

    # The text area with an optional header and key help.
    class Model < TUI::Model
      QUIT        = Widgets::Binding.new(%w(esc), "esc", "quit")
      ABORT       = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "cancel")
      OPEN_EDITOR = Widgets::Binding.new(%w(ctrl+e), "ctrl+e", "open editor")
      SUBMIT      = Widgets::Binding.new(%w(enter), "enter", "submit")

      # The text the editor saved, or nil when it failed.
      class EditedMsg < TUI::Msg
        getter content : String?

        def initialize(@content : String?)
        end
      end

      getter? submitted = false

      @quitting = false
      @help = Widgets::Help.new

      def initialize(@area : Widgets::TextArea, *, header : String, header_style : Style,
                     @auto_width : Bool, @show_help : Bool, padding : {Int32, Int32, Int32, Int32})
        @frame = Frame.new(padding, header, header_style)
      end

      def init : TUI::Cmd?
        @area.focus
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when TUI::ResizeMsg
          @area.width = msg.width - @frame.width if @auto_width
        when EditedMsg
          content = msg.content
          if content.nil?
            @quitting = true
            return TUI::INTERRUPT
          end
          @area.replace(content)
        when TUI::MouseMsg
          msg = @frame.local(msg)
          return nil if press_outside?(msg)
        when TUI::KeyMsg
          case msg
          when ABORT
            @quitting = true
            return TUI::INTERRUPT
          when QUIT
            @quitting = true
            return TUI::QUIT
          when SUBMIT
            @quitting = true
            @submitted = true
            return TUI::QUIT
          when OPEN_EDITOR
            return open_editor
          end
        end
        @area.update(msg)
      end

      def view : String
        return "" if @quitting
        @frame.render([@area.view], (@help.short_view([@area.insert_newline, OPEN_EDITOR, SUBMIT]) if @show_help))
      end

      def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
        return Tesserula::PointerShape::Default if @quitting
        rows = Style.lines(@area.view)[0].size
        0 <= y - @frame.top < rows ? Tesserula::PointerShape::Text : Tesserula::PointerShape::Default
      end

      # A drag may leave the text area, but it can't start on the header or the help.
      private def press_outside?(msg : TUI::MouseMsg) : Bool
        return false if msg.release? || msg.motion? || msg.wheel?
        !(0...Style.lines(@area.view)[0].size).includes?(msg.y)
      end

      private def open_editor : TUI::Cmd
        content = @area.value
        line = @area.line + 1
        -> {
          path = File.tempfile("conchula.", ".md", &.print(content)).path
          TUI::ExecMsg.new(Write.editor_command(path, line)) do |ok|
            text = ok ? (File.read(path) rescue nil) : nil
            File.delete?(path)
            EditedMsg.new(text).as(TUI::Msg?)
          end.as(TUI::Msg?)
        }
      end
    end
  end
end
