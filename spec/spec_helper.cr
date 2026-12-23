require "spec"
require "json"
require "../src/gum"

FIXTURES = "#{__DIR__}/fixtures"

# Drives an interactive model the way the program loop does.
module Drive
  extend self

  NO_PADDING = {0, 0, 0, 0}

  # Presses keys by name ("x", "enter", "ctrl+c") and returns the last command.
  def press(model, *names : String) : Gum::TUI::Cmd?
    names.map { |name| model.update(Gum::TUI::KeyMsg.new(key(name))) }.last
  end

  def paste(model, text : String) : Gum::TUI::Cmd?
    model.update(Gum::TUI::PasteMsg.new(text))
  end

  def resize(model, width : Int32, height : Int32 = 24) : Gum::TUI::Cmd?
    model.update(Gum::TUI::ResizeMsg.new(width, height))
  end

  # Sends raw terminal bytes read in one go, as when keys are typed ahead, and
  # stops at the first command that ends the program, as the program does.
  def type_ahead(model, bytes : String) : Gum::TUI::Cmd?
    Gum::TUI::InputParser.new.feed(bytes.to_slice, true).each do |msg|
      cmd = model.update(msg)
      return cmd if cmd == Gum::TUI::QUIT || cmd == Gum::TUI::INTERRUPT
    end
    nil
  end

  # Returns the lines of the view without styling or trailing blanks.
  def lines(model) : Array(String)
    Gum::Ansi.strip(model.view).lines.map(&.rstrip)
  end

  def widest(model) : Int32
    lines(model).max_of? { |line| UnicodeWidth.of(line) } || 0
  end

  private def key(name : String) : Gum::TUI::Key
    return Gum::TUI::Key.char(name[0]) if name.size == 1
    *mods, code = name.split('+')
    Gum::TUI::Key.new(code, ctrl: mods.includes?("ctrl"), alt: mods.includes?("alt"), shift: mods.includes?("shift"))
  end
end
