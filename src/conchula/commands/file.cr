module Conchula
  CLI.declare FilePicker, "Pick a file from a folder", command: "file" do
    key_map
    arg "path", :string, "The path to the folder to begin traversing", optional: true, env: true
    flag "cursor", :string, "The cursor character", short: 'c', default: ">", env: true
    flag "all", :bool, "Show hidden and 'dot' files", short: 'a', default: "false", env: true
    flag "permissions", :bool, "Show file permissions", short: 'p', default: "true", negatable: true, env: "CONCHULA_FILE_PERMISSION"
    flag "size", :bool, "Show file size", short: 's', default: "true", negatable: true, env: true
    flag "file", :bool, "Allow files selection", default: "true", env: true
    flag "directory", :bool, "Allow directories selection", default: "false", env: true
    flag "show-help", :bool, "Show help key binds", default: "true", negatable: true, env: true
    flag "timeout", :duration, "Timeout until command aborts without a selection", default: "0s", env: true
    flag "mouse", :bool, "Open and pick entries with a click and scroll with the wheel", default: "false", env: true
    flag "header", :string, "Header value", default: "", env: true
    flag "height", :int, "Maximum number of files to display", default: "10", env: true
    styles "cursor.", {"foreground" => "212"}
    styles "symlink.", {"foreground" => "36"}
    styles "directory.", {"foreground" => "99"}
    styles "file."
    styles "permissions.", {"foreground" => "244"}
    styles "selected.", {"bold" => "true", "foreground" => "212"}
    styles "file-size.", {"width" => "8", "align" => "right", "foreground" => "240"}
    styles "header.", {"foreground" => "99"}
    padding

    # Returns the absolute path of the entry the user picks, starting in the directory *path*, or nil when they leave
    # with esc.
    #
    # Raises `Aborted` on ctrl+c, `TimedOut` after *timeout*, and `Error` when both *file* and *directory* are false or
    # there is no terminal.
    #
    # ```
    # config = Conchula.file("/etc", all: true)
    # ```
    def file(path : Path | String = ".") : String?
      Commands::FilePicker.pick(path.to_s, settings)
    end
  end
end

module Conchula::Commands
  # `conchula file`: picks a file or directory below a folder.
  module FilePicker
    def self.run(v : CLI::Values) : Nil
      settings = Settings.new(v)
      unless settings.file? || settings.directory?
        raise Error.new("at least one between --file and --directory must be set")
      end
      selected = pick(v.string("path"), settings) || raise Error.new("no file selected")
      Conchula.stdout.puts selected
    end

    # Returns the picked path, or nil when the user left with esc.
    def self.pick(path : String, settings : Settings) : String?
      unless settings.file? || settings.directory?
        raise Error.new("neither files nor directories may be picked")
      end

      picker = Widgets::FilePicker.new(Conchula.context.path(path.empty? ? "." : path))
      picker.height = settings.height
      picker.auto_height = settings.height <= 0
      picker.cursor = settings.cursor
      picker.dir_allowed = settings.directory?
      picker.file_allowed = settings.file?
      picker.show_permissions = settings.permissions?
      picker.show_size = settings.size?
      picker.show_hidden = settings.all?
      picker.styles = Widgets::FilePicker::Styles.new(
        cursor: settings.cursor_style,
        symlink: settings.symlink_style,
        directory: settings.directory_style,
        file: settings.file_style,
        permission: settings.permissions_style,
        selected: settings.selected_style,
        file_size: settings.file_size_style)

      model = Model.new(picker,
        header: settings.header,
        header_style: settings.header_style,
        show_help: settings.show_help?,
        padding: settings.padding)
      TUI::Program.new(model, timeout: settings.timeout, mouse: settings.mouse?, hover: true).run
      model.selected_path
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
