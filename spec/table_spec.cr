require "./spec_helper"

private def print_table(*args : String) : String
  input, feed = IO.pipe
  result, output = IO.pipe
  feed << "name,qty\napple,3\npear,10\n"
  feed.close
  Conchula.with_context(Conchula::Context.new(input, output, STDERR, {"TERM" => "dumb", "NO_COLOR" => "1"})) do
    Conchula.main(["table", "--print", *args])
  end
  output.close
  result.gets_to_end
end

describe "conchula table --print" do
  it "draws only the lines between cells with --border inner" do
    print_table("--border", "inner").should eq(<<-TABLE)
     name  │ qty 
    ───────┼─────
     apple │ 3   
     pear  │ 10  

    TABLE
  end

  it "frames the table with the other borders" do
    print_table("--border", "normal").lines.first.should eq("┌───────┬─────┐")
  end
end

private def table_picker(count : Int32, height = 10, padding = Drive::NO_PADDING) : Conchula::Widgets::TablePicker
  style = Conchula::Style.new
  rows = Array.new(count) { |i| ["row#{i}", i.to_s] }
  Conchula::Widgets::TablePicker.new(%w(name qty), [8, 4], rows, header: style, cell: style, selected_style: style,
    height: height, show_help: false, padding: padding)
end

describe Conchula::Widgets::TablePicker do
  it "chooses the clicked row" do
    picker = table_picker(4, padding: {2, 0, 0, 1})
    row = Drive.lines(picker).index!(&.includes?("row2"))
    Drive.click(picker, 1, row).should eq Conchula::TUI::QUIT
    picker.selected.should eq %w(row2 2)
  end

  it "chooses the row that scrolled into place" do
    picker = table_picker(20, height: 5)
    Drive.wheel(picker, 12)
    lines = Drive.lines(picker)
    row = lines.index!(&.includes?("row12"))
    Drive.click(picker, 0, row - 1).should eq Conchula::TUI::QUIT
    picker.selected.should eq %w(row11 11)
  end

  it "ignores clicks on the header and past the rows" do
    picker = table_picker(2)
    used = Drive.lines(picker).map_with_index { |line, i| i if line.includes?("row") }.compact
    (-2..14).each { |y| Drive.click(picker, 0, y) unless used.includes?(y) }
    picker.selected.should be_nil
  end

  it "moves the highlight with the wheel and stops at the ends" do
    picker = table_picker(3)
    Drive.wheel(picker, 5)
    picker.cursor.should eq 2
    Drive.wheel(picker, -5)
    picker.cursor.should eq 0
  end

  it "takes the mouse without rows" do
    picker = table_picker(0)
    Drive.wheel(picker, 1)
    (0..4).each { |y| Drive.click(picker, 0, y) }
    picker.selected.should be_nil
  end
end
