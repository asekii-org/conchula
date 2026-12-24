module Conchula::Commands
  # `conchula write`: prompts for multi-line text and prints it.
  module Write
    PLUS_LINE_EDITORS = %w(vi vim nvim nano emacs kak gedit)

    def self.run(v : CLI::Values) : Nil
      value = v.string("value")
      input = Stdin.read(strip_ansi: v.bool("strip-ansi"))
      value = input.delete('\r') if input && !input.empty? && value.empty?

      cursor_mode = v.string("cursor.mode")
      cursor = Widgets::Cursor.new(cursor_mode == "blink" ? Widgets::Cursor::Mode::Blink : Widgets::Cursor::Mode::Static)
      cursor.mode = Widgets::Cursor::Mode::Hide if cursor_mode == "hide"
      v.style("cursor.").foreground.try { |c| cursor.style = Style.new.foreground(c) }

      area = Widgets::TextArea.new(cursor)
      area.prompt = v.string("prompt")
      area.placeholder = v.string("placeholder")
      area.show_line_numbers = v.bool("show-line-numbers")
      area.char_limit = v.int("char-limit")
      area.max_height = v.int("max-lines")
      area.styles = Widgets::TextArea::Styles.new(
        base: v.style("base."), text: Style.new,
        placeholder: v.style("placeholder."), cursor_line: v.style("cursor-line."),
        cursor_line_number: v.style("cursor-line-number."), end_of_buffer: v.style("end-of-buffer."),
        line_number: v.style("line-number."), prompt: v.style("prompt."))
      area.insert_newline = Model::INSERT_NEWLINE
      top, right, bottom, left = padding = CLI.spacing(v.string("padding"))
      area.width = Math.max(0, v.int("width") - left - right)
      area.height = Math.max(0, v.int("height") - top - bottom)
      area.value = value

      model = Model.new(area, header: v.string("header"), header_style: v.style("header."),
        auto_width: v.int("width") < 1, show_help: v.bool("show-help"), padding: padding)
      TUI::Program.new(model, timeout: v.duration("timeout"), mouse: v.bool("mouse"), drag: true).run
      raise Error.new("not submitted") unless model.submitted?
      Conchula.stdout.puts area.value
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
      INSERT_NEWLINE = Widgets::Binding.new(%w(ctrl+j), "ctrl+j", "insert newline")
      QUIT           = Widgets::Binding.new(%w(esc), "esc", "quit")
      ABORT          = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "cancel")
      OPEN_EDITOR    = Widgets::Binding.new(%w(ctrl+e), "ctrl+e", "open editor")
      SUBMIT         = Widgets::Binding.new(%w(enter), "enter", "submit")

      # The text the editor saved, or nil when it failed.
      class EditedMsg < TUI::Msg
        getter content : String?

        def initialize(@content : String?)
        end
      end

      getter? submitted = false

      @quitting = false
      @help = Widgets::Help.new

      def initialize(@area : Widgets::TextArea, *, @header : String, @header_style : Style,
                     @auto_width : Bool, @show_help : Bool, @padding : {Int32, Int32, Int32, Int32})
      end

      def init : TUI::Cmd?
        @area.focus
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when TUI::ResizeMsg
          @area.width = msg.width - @padding[1] - @padding[3] if @auto_width
        when EditedMsg
          content = msg.content
          if content.nil?
            @quitting = true
            return TUI::INTERRUPT
          end
          @area.replace(content)
        when TUI::MouseMsg
          msg = msg.at(msg.x - @padding[3], msg.y - @padding[0] - @header_style.rows(@header))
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
        parts = [] of String
        parts << @header_style.render(@header) unless @header.empty?
        parts << @area.view
        if @show_help
          parts << ""
          parts << @help.short_view([INSERT_NEWLINE, OPEN_EDITOR, SUBMIT])
        end
        Style.new.padding(*@padding).render(Conchula.join_vertical(Pos::LEFT, parts))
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
