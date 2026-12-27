require "./spec_helper"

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
