require "./spec_helper"

private alias Button = Conchula::Widgets::Button
private alias ButtonRow = Conchula::Widgets::ButtonRow
private alias Mouse = Conchula::TUI::MouseMsg

# Buttons of padding 1 and margin 1, so "ab" is 6 wide and covers columns 1 to 4.
private def styles : Button::Styles
  style = Conchula::Style.new.padding(0, 1).margin(0, 1)
  Button::Styles.new(normal: style, focused: style.bold, disabled: style.faint, hovered: Conchula::Style.new.underline)
end

private def row(*texts : String) : ButtonRow
  ButtonRow.new(texts.to_a, styles)
end

private def press(row : ButtonRow, x : Int32, y : Int32 = 0) : Int32?
  row.update(Mouse.new(Mouse::Button::Left, x, y))
end

private def release(row : ButtonRow, x : Int32, y : Int32 = 0) : Int32?
  row.update(Mouse.new(Mouse::Button::Left, x, y, release: true))
end

private def hover(row : ButtonRow, x : Int32, y : Int32 = 0) : Int32?
  row.update(Mouse.new(Mouse::Button::None, x, y, motion: true))
end

describe Conchula::Widgets::Button do
  it "leaves the margins out of what it covers" do
    button = Button.new("ab", styles)
    {button.width, button.height}.should eq({6, 1})
    (-1..6).select { |x| button.hit?(x, 0) }.should eq [1, 2, 3, 4]
    button.hit?(2, 1).should be_false
    button.hit?(2, -1).should be_false
  end

  it "covers a border and every row of its text" do
    look = Conchula::Style.new.border(Conchula::Border::ROUNDED).margin(1, 2)
    button = Button.new("a\nb", Button::Styles.new(normal: look))
    {button.width, button.height}.should eq({7, 6})
    (0...6).select { |y| button.hit?(2, y) }.should eq [1, 2, 3, 4]
    (0...7).select { |x| button.hit?(x, 1) }.should eq [2, 3, 4]
  end

  it "covers nothing while disabled" do
    button = Button.new("ab", styles)
    button.disabled = true
    button.hit?(2, 0).should be_false
  end

  it "keeps its size when the pointer is over it" do
    look = styles.copy_with(hovered: Conchula::Style.new.underline.padding(3).margin(2).foreground("1"))
    button = Button.new("ab", look)
    plain = button.view
    button.hovered = true
    button.view.should_not eq plain
    Conchula::Ansi.strip(button.view).should eq Conchula::Ansi.strip(plain)
    {button.width, button.height}.should eq({6, 1})
  end
end

describe Conchula::Widgets::ButtonRow do
  it "draws the buttons side by side and finds them there" do
    buttons = row("ab", "c")
    Conchula::Ansi.strip(buttons.view).should eq "  ab    c  "
    (0...11).map { |x| buttons.button_at(x, 0) }.should eq [nil, 0, 0, 0, 0, nil, nil, 1, 1, 1, nil]
  end

  it "moves the focus around and past disabled buttons" do
    buttons = row("a", "b", "c")
    buttons.focus.should eq 0
    buttons.buttons[1].disabled = true
    buttons.focus_next
    buttons.focus.should eq 2
    buttons.focus_next
    buttons.focus.should eq 0
    buttons.focus_previous
    buttons.focus.should eq 2
    buttons.focus = 1
    buttons.focus.should eq 2
    buttons.focus = nil
    buttons.focus.should be_nil
    buttons.focus_previous
    buttons.focus.should eq 2
  end

  it "focuses nothing when every button is disabled" do
    button = Button.new("a", styles)
    button.disabled = true
    buttons = ButtonRow.new([button])
    buttons.focus.should be_nil
    buttons.focus_next
    buttons.focus.should be_nil
  end

  it "takes a press and a release on one button as a click" do
    buttons = row("ab", "c")
    press(buttons, 8).should be_nil
    buttons.focus.should eq 0
    release(buttons, 7).should eq 1
    buttons.focus.should eq 1
  end

  it "takes nothing else as a click" do
    buttons = row("ab", "c")
    press(buttons, 2)
    release(buttons, 8).should be_nil
    press(buttons, 0)
    release(buttons, 0).should be_nil
    buttons.buttons[1].disabled = true
    press(buttons, 8)
    release(buttons, 8).should be_nil
    buttons.focus.should eq 0
  end

  it "lights the button under the pointer without focusing it" do
    buttons = row("ab", "c")
    hover(buttons, 8).should be_nil
    buttons.buttons.map(&.hovered?).should eq [false, true]
    buttons.focus.should eq 0
    hover(buttons, 2)
    buttons.buttons.map(&.hovered?).should eq [true, false]
    hover(buttons, 2, 3)
    buttons.buttons.map(&.hovered?).should eq [false, false]
  end
end
