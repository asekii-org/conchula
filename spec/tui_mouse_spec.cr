require "./spec_helper"

private def feed(bytes : String) : Array(Conchula::TUI::Msg)
  Conchula::TUI::InputParser.new.feed(bytes.to_slice)
end

describe "Conchula::TUI mouse input" do
  it "decodes SGR wheel reports with modifiers" do
    m = feed("\e[<69;10;4M").first.as(Conchula::TUI::MouseMsg)
    m.button.should eq(Conchula::TUI::MouseMsg::Button::WheelDown)
    m.shift?.should be_true
    {m.x, m.y}.should eq({9, 3})
  end

  it "decodes presses and releases" do
    feed("\e[<0;1;1M").first.as(Conchula::TUI::MouseMsg).button.left?.should be_true
    feed("\e[<0;1;1m").first.as(Conchula::TUI::MouseMsg).release?.should be_true
  end

  it "decodes moves with and without a button" do
    m = feed("\e[<32;5;5M").first.as(Conchula::TUI::MouseMsg)
    {m.button.left?, m.motion?, m.x, m.y}.should eq({true, true, 4, 4})
    m = feed("\e[<35;5;5M").first.as(Conchula::TUI::MouseMsg)
    {m.button.none?, m.motion?, m.x, m.y}.should eq({true, true, 4, 4})
    feed("\e[<96;5;5M").should be_empty
  end

  it "reads a cursor report only while one is expected" do
    feed("\e[1;2R").first.to_s.should eq("shift+f3")
    parser = Conchula::TUI::InputParser.new
    parser.expect_cursor = true
    msgs = parser.feed("\e[7;2R\e[1;2R".to_slice)
    msgs.first.as(Conchula::TUI::CursorMsg).row.should eq(6)
    msgs.last.to_s.should eq("shift+f3")
  end

  it "moves an event and keeps its flags" do
    m = feed("\e[<20;10;4m").first.as(Conchula::TUI::MouseMsg).at(1, 2)
    {m.x, m.y, m.release?, m.shift?, m.ctrl?, m.alt?}.should eq({1, 2, true, true, true, false})
  end

  it "keeps keys after a report" do
    msgs = feed("\e[<64;1;1Mq")
    msgs.size.should eq(2)
    msgs.last.to_s.should eq("q")
  end
end

describe Conchula::Widgets::Viewport do
  it "scrolls with the wheel and sideways with shift" do
    vp = Conchula::Widgets::Viewport.new(3, 10)
    vp.content = (1..20).map { |i| "line #{i} " + "x" * 30 }.join('\n')
    vp.update(Conchula::TUI::MouseMsg.new(:wheel_down, 0, 0))
    vp.y_offset.should eq(3)
    vp.update(Conchula::TUI::MouseMsg.new(:wheel_down, 0, 0, shift: true))
    vp.x_offset.should eq(6)
    vp.update(Conchula::TUI::MouseMsg.new(:wheel_left, 0, 0))
    vp.x_offset.should eq(0)
  end

  it "keeps the gutter in place while lines scroll sideways" do
    vp = Conchula::Widgets::Viewport.new(2, 12)
    vp.gutter = ->(i : Int32) { "#{i + 1}| " }
    vp.gutter_width = 3
    vp.content = "abcdefghijklmn\nopqrstuvwxyz"
    vp.x_offset = 4
    vp.visible_lines.should eq(["1| efghijklm", "2| stuvwxyz"])
    vp.goto_line_end
    vp.x_offset.should eq(5)
  end
end
