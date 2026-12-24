require "./spec_helper"

describe "Conchula::TUI::Program.uncook" do
  it "turns newlines typed before raw mode back into carriage returns" do
    buf = "ab\ncd\n".to_slice.dup
    Conchula::TUI::Program.uncook(buf, buf.size, 3).should eq 0
    String.new(buf).should eq "ab\rcd\n"
  end

  it "carries the cooked count across reads" do
    buf = "a\nb".to_slice.dup
    Conchula::TUI::Program.uncook(buf, buf.size, 5).should eq 2
    String.new(buf).should eq "a\rb"
  end

  it "leaves input after raw mode alone" do
    buf = "\n".to_slice.dup
    Conchula::TUI::Program.uncook(buf, 1, 0).should eq 0
    String.new(buf).should eq "\n"
  end
end
