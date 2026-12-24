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

describe Conchula::TUI::InputParser do
  describe "split reads" do
    it "joins an escape sequence split anywhere" do
      parse("\e", "[A").should eq ["up"]
      parse("\e[", "A").should eq ["up"]
      parse("\e[1;", "5C").should eq ["ctrl+right"]
      parse("\e[<0;", "5;7M").should eq ["MouseMsg"]
    end

    it "joins a character split between reads" do
      parse(Bytes[0xc3], Bytes[0xa9]).should eq ["é"]
    end

    it "reads a lone esc once no more bytes come" do
      parse("\e").should eq ["esc"]
    end

    it "keeps a paste open until its end arrives whole" do
      parse("\e[20", "0~hi\e[201~").should eq ["paste:hi"]
      parse("\e[200~hi\e[20", "1~", "x").should eq ["paste:hi", "x"]
      parse("\e[200~a\e", "[201~", "\u0003").should eq ["paste:a", "ctrl+c"]
    end

    it "keeps bytes that only look like the end of a paste" do
      parse("\e[200~a\e[2", "0x\e[201~").should eq ["paste:a\e[20x"]
    end

    it "does not hold back input outside a paste once flushed" do
      parser = Conchula::TUI::InputParser.new
      parser.feed("\e[200~ab".to_slice, flush: false)
      parser.pending?.should be_false
      parser.feed("\e[".to_slice, flush: false)
      parser.pending?.should be_false
    end
  end

  describe "legacy keys" do
    it "names control keys" do
      parse("\u0000", "\u0008", "\u001f", "\r", "\t", "\u007f").should eq ["ctrl+space", "ctrl+h", "ctrl+_", "enter",
                                                                           "tab", "backspace"]
    end

    it "names alt keys" do
      parse("\eb").should eq ["alt+b"]
      parse("\eA").should eq ["alt+shift+a"]
      parse("\e\u007f").should eq ["alt+backspace"]
      parse("\e<").should eq ["alt+<"]
    end

    it "names keys with modifiers" do
      parse("\e[1;2A", "\e[3;5~", "\e[Z", "\e[1;9D").should eq ["shift+up", "ctrl+delete", "shift+tab", "super+left"]
    end

    it "reads function keys up to f20" do
      parse("\eOP", "\e[24~", "\e[25~", "\e[34~").should eq ["f1", "f12", "f13", "f20"]
    end

    it "reads SS3 keys with modifiers and the application keypad" do
      parse("\eO2A", "\eOM", "\eO2M", "\eOq", "\eOk").should eq ["shift+up", "enter", "shift+enter", "1", "+"]
    end

    it "reads rxvt's modified keys" do
      parse("\e[a", "\eOc", "\e[2$", "\e[3^", "\e\e[A").should eq ["shift+up", "ctrl+right", "shift+insert",
                                                                   "ctrl+delete", "alt+up"]
    end

    it "reads the Linux console's function keys" do
      parse("\e[[A", "\e[[E").should eq ["f1", "f5"]
    end

    it "reads alt with [ and O once nothing follows" do
      parse("\e[").should eq ["alt+["]
      parse("\eO").should eq ["alt+shift+o"]
    end
  end

  describe "modifyOtherKeys" do
    it "reads CSI 27 ; mods ; code ~" do
      parse("\e[27;2;13~", "\e[27;5;13~", "\e[27;5;9~", "\e[27;6;65~").should eq ["shift+enter", "ctrl+enter",
                                                                                  "ctrl+tab", "ctrl+shift+a"]
    end
  end

  describe "kitty keyboard protocol" do
    it "reads keys with modifiers" do
      parse("\e[13;2u", "\e[99;5u", "\e[27u", "\e[127;5u", "\e[32;5u").should eq ["shift+enter", "ctrl+c", "esc",
                                                                                  "ctrl+backspace", "ctrl+space"]
    end

    it "names shifted keys as their legacy encoding does" do
      parse("\e[97:65;6u", "\e[44:60;4u", "\e[97;4u", "\e[127;2u").should eq ["ctrl+shift+a", "alt+<",
                                                                              "alt+shift+a", "backspace"]
    end

    it "types the text of keys with shift alone" do
      parse("\e[97:65;2u", "\e[49:33;2u").should eq ["A", "!"]
    end

    it "reads super and function keys" do
      parse("\e[97;9u", "\e[57376u", "\e[57399u", "\e[57399;5u").should eq ["super+a", "f13", "0", "ctrl+0"]
    end

    it "drops releases and modifier keys" do
      parse("\e[97;1:3u", "\e[57441;2u").should be_empty
    end
  end

  describe "terminal replies" do
    it "drops OSC and DCS strings" do
      parse("\e]11;rgb:0000/0000/0000\e\\x").should eq ["x"]
      parse("\e]11;rgb:0", "000\a").should be_empty
      parse("\eP1+r\e\\").should be_empty
    end

    it "drops mode and protocol reports" do
      parse("\e[?2004;1$y", "\e[?5u", "\e[>1;2c").should be_empty
    end
  end
end

describe Conchula::TUI::Key do
  it "puts super after alt in the keystroke" do
    Conchula::TUI::Key.new("a", ctrl: true, alt: true, shift: true, super: true).to_s.should eq "ctrl+alt+super+shift+a"
  end

  it "types no character with super held" do
    Conchula::TUI::Key.new("a", "a", super: true).char?.should be_nil
  end
end

describe "Conchula::TUI::Program.read_input" do
  it "reads a lone esc once the rest does not come" do
    reader, writer = IO.pipe
    keys = [] of String
    writer.write("\e".to_slice)
    spawn do
      sleep Conchula::TUI::Program::ESCAPE_WAIT * 3
      writer.write("x".to_slice)
      writer.close
    end
    Conchula::TUI::Program.read_input(reader, Conchula::TUI::InputParser.new) do |msgs|
      msgs.each { |m| keys << m.as(Conchula::TUI::KeyMsg).key.to_s }
      true
    end
    keys.should eq ["esc", "x"]
  end

  it "joins a sequence whose rest comes soon" do
    reader, writer = IO.pipe
    keys = [] of String
    writer.write("\e[".to_slice)
    spawn do
      sleep Conchula::TUI::Program::ESCAPE_WAIT / 5
      writer.write("A".to_slice)
      writer.close
    end
    Conchula::TUI::Program.read_input(reader, Conchula::TUI::InputParser.new) do |msgs|
      msgs.each { |m| keys << m.as(Conchula::TUI::KeyMsg).key.to_s }
      true
    end
    keys.should eq ["up"]
  end

  it "stops when the block says so" do
    reader, writer = IO.pipe
    writer.write("ab".to_slice)
    calls = 0
    Conchula::TUI::Program.read_input(reader, Conchula::TUI::InputParser.new) do
      calls += 1
      false
    end
    calls.should eq 1
    writer.close
  end
end

describe Conchula::TUI::Renderer do
  it "turns on the kitty protocol, and modifyOtherKeys only for xterm's kind" do
    Conchula::TUI::Renderer.keyboard("xterm-kitty")[0].should eq Conchula::TUI::Renderer::KITTY_ON + Conchula::TUI::Renderer::MODIFY_ON
    Conchula::TUI::Renderer.keyboard("alacritty").should eq({Conchula::TUI::Renderer::KITTY_ON, Conchula::TUI::Renderer::KITTY_OFF})
    Conchula::TUI::Renderer.keyboard("linux").should eq({"", ""})
    Conchula::TUI::Renderer.keyboard(nil).should eq({"", ""})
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
  term = Tesserula::Terminal.new(80, 24, Tesserula::Terminal::Options.new)
  emulator = Tesserula::VT::Emulator.new(term, Tesserula::VT::Emulator::Options.new(glyphs: false))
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
