require "./spec_helper"

private def write_model(*, value = "", auto_width = true) : Conchula::Commands::Write::Model
  area = Conchula::Widgets::TextArea.new
  area.prompt = ""
  area.show_line_numbers = false
  area.insert_newline = Conchula::Commands::Write::Model::INSERT_NEWLINE
  area.width = 40
  area.height = 5
  area.value = value
  Conchula::Commands::Write::Model.new(area, header: "", header_style: Conchula::Style.new, auto_width: auto_width,
    show_help: false, padding: Drive::NO_PADDING).tap(&.init)
end

private def value(model) : String
  model.@area.value
end

describe Conchula::Commands::Write::Model do
  it "adds lines with ctrl+j and submits with enter" do
    model = write_model
    Drive.press(model, "a", "ctrl+j", "b", "enter").should eq Conchula::TUI::QUIT
    model.submitted?.should be_true
    value(model).should eq "a\nb"
  end

  it "leaves without submitting on esc and ctrl+c" do
    {"esc" => Conchula::TUI::QUIT, "ctrl+c" => Conchula::TUI::INTERRUPT}.each do |name, cmd|
      model = write_model(value: "x")
      Drive.press(model, name).should eq cmd
      model.submitted?.should be_false
    end
  end

  it "takes text and enter typed ahead" do
    model = write_model
    Drive.type_ahead(model, "a\nb\rrest").should eq Conchula::TUI::QUIT
    value(model).should eq "a\nb"
  end

  it "keeps the lines of pasted text" do
    model = write_model
    Drive.paste(model, "one\ntwo\n日本")
    model.submitted?.should be_false
    value(model).should eq "one\ntwo\n日本"
  end

  it "wraps to the window without changing the text" do
    text = "日本語 and some more words that need wrapping"
    model = write_model(value: text)
    {30, 12, 60}.each do |width|
      Drive.resize(model, width)
      Drive.widest(model).should be <= width
    end
    value(model).should eq text
  end

  it "takes the text back from the editor" do
    model = write_model(value: "old")
    model.update(Conchula::Commands::Write::Model::EditedMsg.new("new\ntext"))
    value(model).should eq "new\ntext"
  end

  it "keeps the text given to the editor from other users" do
    model = write_model(value: "secret")
    cmd = Drive.press(model, "ctrl+e").not_nil!
    msg = cmd.call.as(Conchula::TUI::ExecMsg)
    path = msg.argv.last.sub(/:\d+$/, "")
    (File.info(path).permissions.value & 0o777).should eq 0o600
    File.read(path).should eq "secret"
    msg.callback.call(true).as(Conchula::Commands::Write::Model::EditedMsg)
    File.exists?(path).should be_false
  end

  it "interrupts when the editor fails" do
    model = write_model(value: "old")
    model.update(Conchula::Commands::Write::Model::EditedMsg.new(nil)).should eq Conchula::TUI::INTERRUPT
    model.submitted?.should be_false
  end
end
