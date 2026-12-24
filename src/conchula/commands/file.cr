module Conchula::Commands
  # `conchula file`: picks a file or directory below a folder.
  module FilePicker
    def self.run(v : CLI::Values) : Nil
      file, directory = v.bool("file"), v.bool("directory")
      raise Error.new("at least one between --file and --directory must be set") unless file || directory
      path = v.string("path")
      path = Conchula.context.path(path.empty? ? "." : path)

      picker = Widgets::FilePicker.new(path)
      picker.height = v.int("height")
      picker.auto_height = v.int("height") <= 0
      picker.cursor = v.string("cursor")
      picker.dir_allowed = directory
      picker.file_allowed = file
      picker.show_permissions = v.bool("permissions")
      picker.show_size = v.bool("size")
      picker.show_hidden = v.bool("all")
      picker.styles = Widgets::FilePicker::Styles.new(
        cursor: v.style("cursor."), symlink: v.style("symlink."), directory: v.style("directory."),
        file: v.style("file."), permission: v.style("permissions."), selected: v.style("selected."),
        file_size: v.style("file-size."))

      model = Model.new(picker, header: v.string("header"), header_style: v.style("header."),
        show_help: v.bool("show-help"), padding: CLI.spacing(v.string("padding")))
      TUI::Program.new(model, timeout: v.duration("timeout"), mouse: v.bool("mouse"), hover: true).run
      selected = model.selected_path || raise Error.new("no file selected")
      Conchula.stdout.puts selected
    end

    # The picker with an optional header and key help.
    class Model < TUI::Model
      NAVIGATE = Widgets::Binding.new(%w(up down), "↓↑", "navigate")
      QUIT     = Widgets::Binding.new(%w(esc q), "esc", "close")
      ABORT    = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "abort")

      getter selected_path : String? = nil

      @quitting = false
      @help = Widgets::Help.new

      def initialize(@picker : Widgets::FilePicker, *, header : String, header_style : Style,
                     @show_help : Bool, padding : {Int32, Int32, Int32, Int32})
        @frame = Frame.new(padding, header, header_style)
        @asked = @picker.auto_height? ? 0 : @picker.height
      end

      def init : TUI::Cmd?
        @picker.init
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when TUI::ResizeMsg
          height = msg.height - @frame.height
          height -= help_view.count('\n') + 1 if @show_help
          # --height asks for at most that many rows; the window still bounds it.
          @picker.height = @asked > 0 ? Math.min(@asked, height) : height
          # Not passed on: the picker's own auto height knows nothing of the header, help and padding.
          return nil
        when TUI::MouseMsg
          msg = @frame.local(msg)
        when TUI::KeyMsg
          case msg
          when ABORT
            @quitting = true
            return TUI::INTERRUPT
          when QUIT
            @quitting = true
            return TUI::QUIT
          end
        end
        cmd = @picker.update(msg)
        if path = @picker.selected_path
          @selected_path = path
          @quitting = true
          return TUI::QUIT
        end
        cmd
      end

      def view : String
        return "" if @quitting
        parts = [@picker.view]
        parts << help_view if @show_help
        @frame.render(parts)
      end

      def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
        @quitting ? Tesserula::PointerShape::Default : @picker.pointer_shape(x - @frame.left, y - @frame.top)
      end

      private def help_view : String
        @help.short_view([NAVIGATE, QUIT, Widgets::FilePicker::SELECT])
      end
    end
  end
end
