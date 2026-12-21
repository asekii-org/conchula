require "./spec_helper"

private alias Area = Gum::Widgets::TextArea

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

private def press(a : Area, code : String, text = "", *, ctrl = false, alt = false, shift = false) : Gum::TUI::Cmd?
  a.update(Gum::TUI::KeyMsg.new(Gum::TUI::Key.new(code, text, ctrl: ctrl, alt: alt, shift: shift)))
end

private def click(a : Area, x : Int32, y : Int32, *, release = false, motion = false) : Gum::TUI::Cmd?
  a.update(Gum::TUI::MouseMsg.new(Gum::TUI::MouseMsg::Button::Left, x, y, release: release, motion: motion))
end

describe "Gum::Widgets::TextArea selection" do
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
    a.update(Gum::TUI::PasteMsg.new("2"))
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

  it "draws the selection in the selection style" do
    a = area("abc")
    press(a, "left", shift: true)
    press(a, "left", shift: true)
    a.view.should contain Gum::Style.new.reverse.render("b")
  end
end
