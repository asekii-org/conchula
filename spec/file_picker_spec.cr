require "./spec_helper"
require "file_utils"

private def picker_in(dir : String, height : Int32) : Conchula::Widgets::FilePicker
  picker = Conchula::Widgets::FilePicker.new(dir)
  picker.height = height
  picker.auto_height = false
  msg = picker.init.not_nil!.call
  picker.update(msg.not_nil!)
  picker
end

private def with_files(count : Int32, &)
  dir = File.tempname("conchula-files")
  Dir.mkdir(dir)
  count.times { |i| File.write(File.join(dir, "f#{i.to_s.rjust(2, '0')}"), "") }
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

private def press(target, key : Conchula::TUI::Key) : Nil
  target.update(Conchula::TUI::KeyMsg.new(key))
end

private def rows(picker : Conchula::Widgets::FilePicker) : Array(String)
  Conchula::Ansi.strip(picker.view).lines
end

describe Conchula::Widgets::FilePicker do
  it "draws exactly its height after paging past either end" do
    with_files(12) do |dir|
      picker = picker_in(dir, 10)
      press(picker, Conchula::TUI::Key.char('K'))
      rows(picker).size.should eq 10
      rows(picker).first.should contain "f00"
      2.times { press(picker, Conchula::TUI::Key.char('J')) }
      rows(picker).size.should eq 10
      rows(picker).last.should match /^>.*f11$/
    end
  end

  it "keeps one row with the selected entry when there is no room" do
    with_files(5) do |dir|
      picker = picker_in(dir, -1)
      picker.height.should eq 1
      {'J' => "f01", 'j' => "f02", 'G' => "f04", 'K' => "f03", 'g' => "f00"}.each do |key, name|
        press(picker, Conchula::TUI::Key.char(key))
        rows(picker).size.should eq 1
        rows(picker).first.should match /^>.*#{name}$/
      end
    end
  end

  it "stays usable in an empty directory" do
    with_files(0) do |dir|
      picker = picker_in(dir, 3)
      "jkJKgG".each_char { |c| press(picker, Conchula::TUI::Key.char(c)) }
      rows(picker).first.should contain "No Files Found"
    end
  end

  it "returns to the entry it left when going back" do
    with_files(20) do |dir|
      "abcde".each_char { |c| Dir.mkdir(File.join(dir, c.to_s)) }
      picker = picker_in(dir, 3)
      "jjjjk".each_char { |c| press(picker, Conchula::TUI::Key.char(c)) }
      before = rows(picker)
      before[1].should match /^>.* d$/
      {'l', 'h'}.each do |key|
        cmd = picker.update(Conchula::TUI::KeyMsg.new(Conchula::TUI::Key.char(key))).not_nil!
        picker.update(cmd.call.not_nil!)
      end
      rows(picker).should eq before
    end
  end

  it "draws control characters in names and link targets as question marks" do
    with_files(0) do |dir|
      name = "b\e]0;owned\a\e[2J\nx"
      File.write(File.join(dir, name), "")
      File.symlink(File.join(dir, name), File.join(dir, "link"))
      picker = picker_in(dir, 4)
      picker.view.should_not contain "\e]0;"
      picker.view.should_not contain "\e[2J"
      picker.view.count('\n').should eq 3
      rows(picker)[0].should contain "b?]0;owned??[2J?x"
      rows(picker)[1].should contain "b?]0;owned??[2J?x"
    end
  end

  it "keeps joiners and icon glyphs in names" do
    with_files(0) do |dir|
      name = "\u{1f468}\u200d\u{1f4bb} \ue0b0"
      File.write(File.join(dir, name), "")
      rows(picker_in(dir, 1)).first.should contain name
    end
  end

  it "draws exactly its height in lines" do
    with_files(3) do |dir|
      picker_in(dir, 6).view.count('\n').should eq 5
    end
  end

  it "keeps the selected entry shown when the height shrinks" do
    with_files(20) do |dir|
      picker = picker_in(dir, 10)
      12.times { picker.update(Conchula::TUI::KeyMsg.new(Conchula::TUI::Key.char('j'))) }
      picker.height = 4
      Conchula::Ansi.strip(picker.view).should contain "f12"
    end
  end
end

private def row_of(target, name : String) : Int32
  Drive.lines(target).index!(&.includes?(name))
end

# Runs the directory read that *cmd* asks for, as the program does.
private def read(target, cmd : Conchula::TUI::Cmd?) : Nil
  target.update(cmd.as(Proc(Conchula::TUI::Msg?)).call.not_nil!)
end

describe "the mouse in the file picker" do
  it "chooses a clicked file below the header and padding" do
    with_files(5) do |dir|
      model = Conchula::Commands::FilePicker::Model.new(picker_in(dir, 10), header: "h\nh",
        header_style: Conchula::Style.new, show_help: false, padding: {1, 0, 0, 2})
      Drive.click(model, 3, row_of(model, "f03")).should eq Conchula::TUI::QUIT
      model.selected_path.should eq File.join(dir, "f03")
    end
  end

  it "ignores clicks past the entries" do
    with_files(2) do |dir|
      picker = picker_in(dir, 6)
      {-1, 2, 5, 6}.each { |y| Drive.click(picker, 0, y).should be_nil }
      picker.selected_path.should be_nil
    end
  end

  it "enters a clicked directory, also through a link, without choosing anything" do
    with_files(1) do |dir|
      Dir.mkdir(File.join(dir, "real"))
      File.write(File.join(dir, "real", "inside"), "")
      File.symlink(File.join(dir, "real"), File.join(dir, "link"))
      %w(real link).each do |name|
        picker = picker_in(dir, 10)
        read(picker, Drive.click(picker, 0, row_of(picker, name)))
        picker.selected_path.should be_nil
        picker.current_directory.should eq File.join(dir, name)
        rows(picker).first.should contain "inside"
      end
    end
  end

  it "chooses a directory when those are allowed, by click and by key" do
    with_files(0) do |dir|
      Dir.mkdir(File.join(dir, "sub"))
      {true, false}.each do |mouse|
        picker = picker_in(dir, 10)
        picker.dir_allowed = true
        picker.file_allowed = false
        mouse ? Drive.click(picker, 0, 0) : Drive.press(picker, "enter")
        picker.selected_path.should eq File.join(dir, "sub")
      end
    end
  end

  it "moves the highlight with the wheel and stops at the ends" do
    with_files(12) do |dir|
      picker = picker_in(dir, 5)
      Drive.wheel(picker, 20)
      rows(picker).last.should match /^>.*f11$/
      Drive.wheel(picker, -20)
      rows(picker).first.should match /^>.*f00$/
    end
  end
end

describe Conchula::Commands::FilePicker::Model do
  it "keeps --height as the most rows across resizes, inside the window" do
    with_files(20) do |dir|
      picker = picker_in(dir, 6)
      model = Conchula::Commands::FilePicker::Model.new(picker, header: "", header_style: Conchula::Style.new,
        show_help: true, padding: {0, 0, 0, 0})
      model.update(Conchula::TUI::ResizeMsg.new(60, 30))
      picker.height.should eq 6
      model.update(Conchula::TUI::ResizeMsg.new(60, 5))
      picker.height.should eq 4
      model.view.count('\n').should be < 5
    end
  end

  it "leaves room for the header, help and padding with an automatic height" do
    with_files(40) do |dir|
      picker = picker_in(dir, 0)
      picker.auto_height = true
      model = Conchula::Commands::FilePicker::Model.new(picker, header: "1\n2\n3\n4\n5\n6",
        header_style: Conchula::Style.new, show_help: true, padding: {3, 0, 0, 0})
      model.update(Conchula::TUI::ResizeMsg.new(60, 20))
      picker.height.should eq 10
      model.view.lines.size.should eq 20
    end
  end

  it "returns the highlighted file, by its exact name, in a window with no room" do
    with_files(0) do |dir|
      {"a", "b\nb", "c"}.each { |name| File.write(File.join(dir, name), "") }
      picker = picker_in(dir, 10)
      model = Conchula::Commands::FilePicker::Model.new(picker, header: "h\nh", header_style: Conchula::Style.new,
        show_help: true, padding: {1, 0, 0, 0})
      model.update(Conchula::TUI::ResizeMsg.new(60, 3))
      press(model, Conchula::TUI::Key.char('J'))
      press(model, Conchula::TUI::Key.new("enter"))
      model.selected_path.should eq File.join(dir, "b\nb")
    end
  end
end
