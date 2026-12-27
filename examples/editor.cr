# Edit a file with the editor widget: `crystal run examples/editor.cr -- FILE`.
require "../src/conchula"

# Fills the terminal with an editor; ctrl+s saves the file and ctrl+q quits.
class FileEditor < Conchula::TUI::Model
  @error : String?

  def initialize(path : String)
    @editor = Conchula::Widgets::Editor.open(path)
  end

  def init : Conchula::TUI::Cmd?
    @editor.focus
  end

  def update(msg : Conchula::TUI::Msg) : Conchula::TUI::Cmd?
    case msg
    when Conchula::TUI::ResizeMsg
      @editor.width = msg.width
      @editor.height = msg.height - 1
      return
    when Conchula::TUI::KeyMsg
      @error = nil
      case msg.key.to_s
      when "ctrl+q" then return Conchula::TUI::QUIT
      when "ctrl+s" then return save
      end
    end
    @editor.update(msg)
  end

  def view : String
    "#{@editor.view}\n#{@error || "ctrl+s save • ctrl+q quit without saving"}"
  end

  private def save : Nil
    @editor.session.buffer.save
    @editor.mark_saved
  rescue e : IO::Error | TextEditUtil::ReadOnlyError
    @error = e.message
  end
end

path = ARGV.first? || abort "usage: crystal run examples/editor.cr -- FILE"
begin
  model = FileEditor.new(path)
rescue e : IO::Error | TextEditUtil::BufferError
  abort e.message
end
Conchula::TUI::Program.new(model, alt_screen: true, mouse: true, drag: true).run
