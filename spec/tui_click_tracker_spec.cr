require "./spec_helper"

private def mouse(button : Conchula::TUI::MouseMsg::Button, y : Int32, **options) : Conchula::TUI::MouseMsg
  Conchula::TUI::MouseMsg.new(button, 0, y, **options)
end

describe Conchula::TUI::ClickTracker do
  it "counts a click when the left button is released where it was pressed" do
    clicks = Conchula::TUI::ClickTracker.new
    clicks.click?(mouse(:left, 2)).should be_false
    clicks.click?(mouse(:left, 2, release: true)).should be_true
    clicks.click?(mouse(:left, 2, release: true)).should be_false
  end

  it "keeps the press while the pointer moves" do
    clicks = Conchula::TUI::ClickTracker.new
    clicks.click?(mouse(:left, 2))
    clicks.click?(mouse(:left, 3, motion: true)).should be_false
    clicks.click?(mouse(:left, 2, release: true)).should be_true
  end

  it "drops the press when released elsewhere, or after another button or the wheel" do
    clicks = Conchula::TUI::ClickTracker.new
    clicks.click?(mouse(:left, 2))
    clicks.click?(mouse(:left, 3, release: true)).should be_false
    {Conchula::TUI::MouseMsg::Button::Right, Conchula::TUI::MouseMsg::Button::WheelDown}.each do |other|
      clicks.click?(mouse(:left, 2))
      clicks.click?(mouse(other, 2)).should be_false
      clicks.click?(mouse(:left, 2, release: true)).should be_false
    end
  end

  it "never counts a click on nothing" do
    clicks = Conchula::TUI::ClickTracker.new
    clicks.click?(mouse(:left, 2), nil)
    clicks.click?(mouse(:left, 2, release: true), nil).should be_false
  end
end
