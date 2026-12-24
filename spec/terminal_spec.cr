require "./spec_helper"

private alias Terminal = Conchula::Widgets::Terminal

# Runs *term*'s reads until its program ends, as `Program` would, and returns how many messages it took.
private def drain(term : Terminal) : Nil
  cmd = term.init
  while cmd
    msg = cmd.call || break
    reply = term.update(msg)
    break if reply == Conchula::TUI::QUIT
    cmd = reply
  end
end

private def key(code : String, text = "", *, ctrl = false, alt = false, shift = false) : Conchula::TUI::Key
  Conchula::TUI::Key.new(code, text, ctrl: ctrl, alt: alt, shift: shift)
end

describe Conchula::Widgets::Terminal do
  it "shows what the program draws, with its styles" do
    term = Terminal.new(["sh", "-c", %(printf '\\033[1;31mhi\\033[0m there\\r\\n\\033[3;5Hx')], 12, 4)
    drain(term)
    term.status.not_nil!.success?.should be_true
    lines = term.view.split('\n')
    lines.size.should eq 4
    Conchula::Ansi.strip(lines[0]).should eq "hi there    "
    lines[0].should start_with "\e[0;1;31mhi\e[0m there"
    Conchula::Ansi.strip(lines[2]).should eq "    x       "
  end

  it "keeps underline shapes and colors, overlines and links" do
    {
      "\\033[4mx"                                   => "\e[0;4mx\e[0m",
      "\\033[4:2mx"                                 => "\e[0;4:2mx\e[0m",
      "\\033[4:3;58:2::255:0:9mx"                   => "\e[0;4:3;58:2::255:0:9mx\e[0m",
      "\\033[4;58:5:3mx"                            => "\e[0;4;58:5:3mx\e[0m",
      "\\033[53mx"                                  => "\e[0;53mx\e[0m",
      "\\033]8;;http://a.b\\007x\\033]8;;\\007"     => "\e]8;;http://a.b\ax\e]8;;\a",
      "\\033]8;id=k;http://a.b\\007x\\033]8;;\\007" => "\e]8;id=k;http://a.b\ax\e]8;;\a",
    }.each do |output, drawn|
      term = Terminal.new(["printf", output], 4, 1)
      term.focused = false
      drain(term)
      term.view.should start_with drawn
    end
  end

  it "sizes the program's terminal to the pane" do
    term = Terminal.new(["sh", "-c", "sleep 0.2; stty size"], 10, 3)
    term.update(Conchula::TUI::ResizeMsg.new(30, 5))
    drain(term)
    Conchula::Ansi.strip(term.view.split('\n')[0]).strip.should eq "5 30"
  end

  it "sends keys as the terminal's bytes" do
    term = Terminal.new(["sh", "-c", "stty raw -echo; printf '>'; head -c 8 | od -An -c | tr -s ' '"], 40, 3)
    msg = term.init.not_nil!.call.not_nil!
    term.update(msg)
    Conchula::Ansi.strip(term.view).should start_with ">"
    [key("a", "a"), key("c", ctrl: true), key("up"), key("x", alt: true), key("enter")].each do |k|
      term.update(Conchula::TUI::KeyMsg.new(k))
    end
    drain(term)
    Conchula::Ansi.strip(term.view.split('\n')[0]).strip.should eq "> a 003 033 [ A 033 x \\r"
  end

  it "maps conchula keys to terminal key events" do
    Terminal.event(key("tab", shift: true)).should eq Tesserula::KeyEvent.new(key: Tesserula::Key::Tab, mods: Tesserula::Mods::Shift)
    Terminal.event(key("space", " ")).not_nil!.text.should eq " "
    Terminal.event(key("space", ctrl: true)).not_nil!.code.should eq ' '.ord
    event = Terminal.event(key("x", alt: true, shift: true)).not_nil!
    {event.code, event.shifted, event.text}.should eq({'x'.ord, 'X'.ord, "X"})
    event.mods.should eq(Tesserula::Mods::Alt | Tesserula::Mods::Shift)
    Terminal.event(key("nosuchkey")).should be_nil
  end

  it "reverses the cursor cell only while focused" do
    term = Terminal.new(["sh", "-c", "printf ab"], 5, 1)
    drain(term)
    term.view.should contain "\e[0;7m \e[0m"
    term.focused = false
    term.view.should_not contain "\e[0;7m"
  end

  it "scrolls its history with the wheel" do
    term = Terminal.new(["sh", "-c", "seq 10"], 5, 3)
    drain(term)
    Conchula::Ansi.strip(term.view.split('\n')[0]).strip.should eq "9"
    term.update(Conchula::TUI::MouseMsg.new(Conchula::TUI::MouseMsg::Button::WheelUp, 0, 0))
    term.scroll.should eq 3
    Conchula::Ansi.strip(term.view.split('\n')[0]).strip.should eq "6"
  end
end

private def mouse(button, x, y, *, release = false, motion = false, alt = false) : Conchula::TUI::MouseMsg
  Conchula::TUI::MouseMsg.new(button, x, y, release: release, motion: motion, alt: alt)
end

private LEFT = Conchula::TUI::MouseMsg::Button::Left

describe "Conchula::Widgets::Terminal selection" do
  it "selects a drag, shows it reversed and copies it on release" do
    term = Terminal.new(["sh", "-c", "printf 'hello world'"], 20, 2)
    drain(term)
    term.update(mouse(LEFT, 1, 0)).should be_nil
    term.update(mouse(LEFT, 3, 0, motion: true))
    term.selected.should eq "ell"
    term.view.should contain "\e[0;7mell"
    term.update(mouse(LEFT, 3, 0, release: true)).should_not be_nil # copies; not run here
    term.selected.should eq "ell"
  end

  it "selects words on a double click and lines on a triple click" do
    term = Terminal.new(["sh", "-c", "printf 'hello world\\nnext'"], 20, 3)
    drain(term)
    term.update(mouse(LEFT, 7, 0))
    term.update(mouse(LEFT, 7, 0, release: true)).should be_nil
    term.selected.should be_nil
    term.update(mouse(LEFT, 7, 0))
    term.selected.should eq "world"
    term.update(mouse(LEFT, 7, 0, release: true))
    term.update(mouse(LEFT, 7, 0))
    term.selected.should eq "hello world"
  end

  it "leaves the mouse to a program that reads it, unless alt is held" do
    term = Terminal.new(["sh", "-c", "printf 'abc\\033[?1000h'; sleep 0.3"], 10, 2)
    msg = term.init.not_nil!.call.not_nil!
    term.update(msg)
    term.emulator.mouse_tracking?.should be_true
    term.update(mouse(LEFT, 0, 0))
    term.selected.should be_nil
    term.update(mouse(LEFT, 0, 0, release: true))
    term.update(mouse(LEFT, 0, 0, alt: true))
    term.update(mouse(LEFT, 2, 0, motion: true, alt: true))
    term.selected.should eq "abc"
    term.close
  end
end
