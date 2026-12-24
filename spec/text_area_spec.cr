require "./spec_helper"

private alias Area = Conchula::Widgets::TextArea

private def area(text : String) : Area
  a = Area.new
  a.show_line_numbers = false
  a.prompt = "> "
  a.width = 20
  a.height = 4
  a.focus
  a.value = text
  a
end

private def press(a : Area, code : String, text = "", *, ctrl = false, alt = false, shift = false) : Conchula::TUI::Cmd?
  a.update(Conchula::TUI::KeyMsg.new(Conchula::TUI::Key.new(code, text, ctrl: ctrl, alt: alt, shift: shift)))
end

private def click(a : Area, x : Int32, y : Int32, *, release = false, motion = false) : Conchula::TUI::Cmd?
  a.update(Conchula::TUI::MouseMsg.new(Conchula::TUI::MouseMsg::Button::Left, x, y, release: release, motion: motion))
end

describe "Conchula::Widgets::TextArea selection" do
  it "selects with shift and arrows, across lines" do
    a = area("one two\nthree")
    press(a, "left", shift: true)
    press(a, "left", shift: true)
    a.selected.should eq "ee"
    press(a, "up", shift: true)
    a.selected.should eq " two\nthree"
    press(a, "home", shift: true)
    a.selected.should eq "one two\nthree"
  end

  it "selects words with alt+shift and drops the selection on a plain move" do
    a = area("one two three")
    press(a, "left", alt: true, shift: true)
    a.selected.should eq "three"
    press(a, "left")
    a.selected.should be_nil
  end

  it "replaces the selection with typed text and deletes it with backspace" do
    a = area("one two three")
    press(a, "left", alt: true, shift: true)
    press(a, "x", "x")
    a.value.should eq "one two x"
    press(a, "left", alt: true, shift: true)
    press(a, "left", alt: true, shift: true)
    press(a, "backspace")
    a.value.should eq "one "
  end

  it "cuts with ctrl+x and copies with alt+w, keeping the selection" do
    a = area("one two")
    press(a, "home", shift: true)
    press(a, "w", alt: true).should_not be_nil
    a.selected.should eq "one two"
    press(a, "x", ctrl: true).should_not be_nil
    a.value.should eq ""
  end

  it "replaces the selection with a paste" do
    a = area("one two")
    press(a, "left", alt: true, shift: true)
    a.update(Conchula::TUI::PasteMsg.new("2"))
    a.value.should eq "one 2"
  end

  it "selects with the mouse past the prompt, by drag, double and triple click" do
    a = area("alpha beta\ngamma")
    click(a, 2, 0)
    click(a, 6, 0, motion: true)
    a.selected.should eq "alph"
    click(a, 6, 0, release: true).should_not be_nil
    click(a, 4, 1)
    click(a, 4, 1, release: true)
    a.selected.should be_nil
    click(a, 4, 1)
    a.selected.should eq "gamma"
    click(a, 4, 1, release: true)
    click(a, 4, 1)
    a.selected.should eq "gamma"
    click(a, 4, 1, release: true)
    click(a, 9, 0)
    click(a, 9, 0, release: true)
    click(a, 9, 0)
    a.selected.should eq "beta"
  end

  it "scrolls with the wheel, keeping the cursor in view" do
    a = area((0..9).join('\n'))
    Drive.resize(a, 20)
    Drive.lines(a).should eq ["> 6", "> 7", "> 8", "> 9"]
    Drive.wheel(a, -1)
    Drive.lines(a).should eq ["> 3", "> 4", "> 5", "> 6"]
    a.row.should eq 6
    Drive.wheel(a, -5)
    Drive.lines(a).first.should eq "> 0"
    a.row.should eq 3
    Drive.wheel(a, 5)
    Drive.lines(a).last.should eq "> 9"
    a.row.should eq 6
  end

  it "doesn't scroll text that fits" do
    a = area("a\nb")
    Drive.wheel(a, 2)
    Drive.wheel(a, -2)
    a.row.should eq 1
    Drive.lines(a).first(2).should eq ["> a", "> b"]
  end

  it "selects nothing when the wheel follows a click" do
    a = area((0..9).join('\n'))
    Drive.resize(a, 20)
    click(a, 2, 3)
    click(a, 2, 3, release: true)
    Drive.wheel(a, -2)
    a.selected.should be_nil
  end

  it "draws the selection in the selection style" do
    a = area("abc")
    press(a, "left", shift: true)
    press(a, "left", shift: true)
    a.view.should contain Conchula::Style.new.reverse.render("b")
  end
end

private def type(a : Area, text : String) : Nil
  text.each_char { |c| press(a, c.to_s, c.to_s) }
end

private def undo(a : Area) : Nil
  press(a, "z", ctrl: true)
end

private def redo(a : Area) : Nil
  press(a, "y", ctrl: true)
end

describe "Conchula::Widgets::TextArea undo" do
  it "undoes and redoes typing a word at a time" do
    a = area("")
    type(a, "one two")
    undo(a)
    a.value.should eq "one "
    undo(a)
    a.value.should eq ""
    undo(a)
    a.value.should eq ""
    2.times { redo(a) }
    a.value.should eq "one two"
    a.col.should eq 7
    redo(a)
    a.value.should eq "one two"
  end

  it "starts a step after the cursor moved" do
    a = area("")
    type(a, "ab")
    press(a, "left")
    type(a, "c")
    a.value.should eq "acb"
    undo(a)
    a.value.should eq "ab"
    a.col.should eq 1
    undo(a)
    a.value.should eq ""
  end

  it "keeps the text it was given and forgets steps when set anew" do
    a = area("given")
    undo(a)
    a.value.should eq "given"
    type(a, "x")
    a.value = "new"
    undo(a)
    a.value.should eq "new"
  end

  it "undoes a run of deletes in one step" do
    a = area("one two")
    3.times { press(a, "backspace") }
    a.value.should eq "one "
    undo(a)
    a.value.should eq "one two"
    press(a, "home")
    2.times { press(a, "delete") }
    a.value.should eq "e two"
    undo(a)
    a.value.should eq "one two"
  end

  {
    "ctrl+t" => "one tow", "alt+u" => "one TWO", "alt+c" => "one Two", "ctrl+k" => "one ", "ctrl+u" => "two",
    "alt+d" => "one ", "ctrl+w" => "two", "enter" => "one \ntwo",
  }.each do |key, expected|
    it "undoes #{key}" do
      a = area("one two")
      press(a, "left", alt: true) unless key == "ctrl+t"
      mod, _, code = key.rpartition('+')
      press(a, code, ctrl: mod == "ctrl", alt: mod == "alt")
      a.value.should eq expected
      undo(a)
      a.value.should eq "one two"
      redo(a)
      a.value.should eq expected
    end
  end

  it "undoes a paste, a replaced selection and a replaced text in one step each" do
    a = area("one two")
    a.update(Conchula::TUI::PasteMsg.new("\nthree four"))
    a.value.should eq "one two\nthree four"
    undo(a)
    a.value.should eq "one two"
    press(a, "left", alt: true, shift: true)
    type(a, "xy")
    a.value.should eq "one xy"
    undo(a)
    a.value.should eq "one two"
    a.selected.should be_nil
    a.replace("edited\nelsewhere")
    undo(a)
    a.value.should eq "one two"
  end

  it "drops the redo steps on a new edit" do
    a = area("")
    type(a, "a")
    undo(a)
    type(a, "b")
    redo(a)
    a.value.should eq "b"
  end
end

describe "Conchula::Widgets::TextArea#prompt_past_end?" do
  it "leaves the prompt out of rows past the text" do
    a = area("one")
    Conchula::Ansi.strip(a.view).lines.map(&.rstrip).should eq ["> one", ">", ">", ">"]
    a.prompt_past_end = false
    Conchula::Ansi.strip(a.view).lines.map(&.rstrip).should eq ["> one", "", "", ""]
    a.value = ""
    a.placeholder = "type"
    Conchula::Ansi.strip(a.view).lines.map(&.rstrip).should eq ["> type", "", "", ""]
  end
end
