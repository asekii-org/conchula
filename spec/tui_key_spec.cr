require "./spec_helper"

# Returns the names of the messages *chunks* make when each arrives in its own read, flushed only at the end.
private def parse(*chunks : String | Bytes) : Array(String)
  parser = Conchula::TUI::InputParser.new
  msgs = chunks.flat_map { |chunk| parser.feed(chunk.to_slice, flush: false) }
  msgs.concat(parser.feed(Bytes.empty, flush: true))
  msgs.map do |msg|
    case msg
    when Conchula::TUI::KeyMsg   then msg.key.to_s
    when Conchula::TUI::PasteMsg then "paste:#{msg.text}"
    else                              msg.class.name.split("::").last
    end
  end
end

describe Conchula::Widgets::TextArea do
  it "moves and deletes by words with ctrl" do
    area = Conchula::Widgets::TextArea.new
    area.focus
    area.value = "one two three"
    Drive.press(area, "ctrl+left", "ctrl+backspace")
    area.value.should eq "one three"
    Drive.press(area, "ctrl+delete")
    area.value.should eq "one "
  end

  it "steps over a cluster as one character" do
    area = Conchula::Widgets::TextArea.new
    area.focus
    area.value = "ae\u0301b"
    Drive.press(area, "left", "backspace")
    area.value.should eq "ab"
    area.value = "x👍🏽"
    Drive.press(area, "backspace")
    area.value.should eq "x"
    area.value = "x👩\u200D💻"
    Drive.press(area, "backspace")
    area.value.should eq "x"
  end

  it "adds a line with shift+enter" do
    area = Conchula::Widgets::TextArea.new
    area.focus
    Drive.press(area, "a", "shift+enter", "b")
    area.value.should eq "a\nb"
  end
end

describe Conchula::Widgets::TextInput do
  it "deletes words with ctrl and steps over clusters" do
    input = Conchula::Widgets::TextInput.new
    input.focus
    input.value = "one two"
    Drive.press(input, "ctrl+backspace")
    input.value.should eq "one "
    input.value = "ae\u0301"
    Drive.press(input, "backspace")
    input.value.should eq "a"
    input.value = "e\u0301x"
    input.pos = 0
    Drive.press(input, "delete")
    input.value.should eq "x"
  end
end

describe "kitty keys that legacy encoding merges" do
  it "keeps the legacy names of ctrl+[, ctrl+i and ctrl+m" do
    parse("\e[91;5u", "\e[105;5u", "\e[109;5u").should eq ["esc", "tab", "enter"]
  end

  it "keeps them apart with more modifiers" do
    parse("\e[105;6u", "\e[105;7u").should eq ["ctrl+shift+i", "ctrl+alt+i"]
  end

  it "goes by the US layout for commands on another layout" do
    parse("\e[1089::99;5u", "\e[1089::99u").should eq ["ctrl+c", "с"]
  end

  it "keeps an esc typed just before a mouse report" do
    parse("\e\e[<0;1;1M").should eq ["esc", "MouseMsg"]
  end
end

# Returns what a program on a terminal gets for the keys *bytes* make, after it sent *setup*.
private def guest_gets(bytes : String, setup : String = "") : String
  term = VTUtil::Terminal.new(80, 24, VTUtil::Terminal::Options.new)
  emulator = VTUtil::Emulator.new(term, VTUtil::Emulator::Options.new(glyphs: false))
  emulator.feed(setup) unless setup.empty?
  emulator.take_output if emulator.output?
  Conchula::TUI::InputParser.new.feed(bytes.to_slice).each do |msg|
    next unless msg.is_a?(Conchula::TUI::KeyMsg)
    Conchula::Widgets::Terminal.event(msg.key).try { |event| emulator.key(event) }
  end
  emulator.output? ? String.new(emulator.take_output) : ""
end

describe "keys sent on to a program in a pane" do
  it "sends a program without the kitty protocol the legacy bytes" do
    {
      "\e[32;5u"    => "\0",
      "\e[91;5u"    => "\e",
      "\e[47;5u"    => "\u001f",
      "\e[97;6u"    => "\u0001",
      "\e[13;2u"    => "\r",
      "\e[97:65;4u" => "\eA",
      "\e[99;5u"    => "\u0003",
      "\e[1;5C"     => "\e[1;5C",
      "x"           => "x",
    }.each { |typed, sent| guest_gets(typed).should eq(sent), "for #{typed.inspect}" }
  end

  it "sends a program that asked for the kitty protocol its encoding" do
    guest_gets("\e[13;2u", "\e[>1u").should eq "\e[13;2u"
    guest_gets("\e[97;6u", "\e[>1u").should eq "\e[97;6u"
    guest_gets("\e[97;5u", "\e[>1u").should eq "\e[97;5u"
  end
end

describe "keys that kitty mode names apart" do
  it "reads alt with ], P and _ once nothing follows" do
    parse("\e]").should eq ["alt+]"]
    parse("\eP").should eq ["alt+shift+p"]
    parse("\e_").should eq ["alt+_"]
  end

  it "types a space with shift+space" do
    {"\e[32;2u", "\e[27;2;32~"}.each do |bytes|
      input = Conchula::Widgets::TextInput.new
      input.focus
      Conchula::TUI::InputParser.new.feed(bytes.to_slice).each { |msg| input.update(msg) }
      input.value.should eq(" "), "for #{bytes.inspect}"
    end
  end

  it "submits a prompt with shift+enter" do
    (Conchula::Commands::Input::SUBMIT === Drive.key("shift+enter")).should be_true
  end
end
