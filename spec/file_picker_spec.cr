require "./spec_helper"
require "file_utils"

private def picker_in(dir : String, height : Int32) : Gum::Widgets::FilePicker
  picker = Gum::Widgets::FilePicker.new(dir)
  picker.height = height
  picker.auto_height = false
  msg = picker.init.not_nil!.call
  picker.update(msg.not_nil!)
  picker
end

private def with_files(count : Int32, &)
  dir = File.tempname("gum-files")
  Dir.mkdir(dir)
  count.times { |i| File.write(File.join(dir, "f#{i.to_s.rjust(2, '0')}"), "") }
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

describe Gum::Widgets::FilePicker do
  it "draws exactly its height in lines" do
    with_files(3) do |dir|
      picker_in(dir, 6).view.count('\n').should eq 5
    end
  end

  it "keeps the selected entry shown when the height shrinks" do
    with_files(20) do |dir|
      picker = picker_in(dir, 10)
      12.times { picker.update(Gum::TUI::KeyMsg.new(Gum::TUI::Key.char('j'))) }
      picker.height = 4
      Gum::Ansi.strip(picker.view).should contain "f12"
    end
  end
end

describe Gum::Commands::FilePicker::Model do
  it "keeps --height as the most rows across resizes, inside the window" do
    with_files(20) do |dir|
      picker = picker_in(dir, 6)
      model = Gum::Commands::FilePicker::Model.new(picker, header: "", header_style: Gum::Style.new,
        show_help: true, padding: {0, 0, 0, 0})
      model.update(Gum::TUI::ResizeMsg.new(60, 30))
      picker.height.should eq 6
      model.update(Gum::TUI::ResizeMsg.new(60, 5))
      picker.height.should eq 4
      model.view.count('\n').should be < 5
    end
  end
end
