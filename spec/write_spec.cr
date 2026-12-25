require "./spec_helper"

private def write_model(*, value = "", auto_width = true, header = "", padding = Drive::NO_PADDING, show_help = false) : Conchula::Commands::Write::Model
  area = Conchula::Widgets::TextArea.new
  area.prompt = ""
  area.show_line_numbers = false
  area.insert_newline = Conchula::Commands::NewLine.binding({"TERM" => "xterm-kitty"})
  area.width = 40
  area.height = 5
  area.value = value
  Conchula::Commands::Write::Model.new(area, header: header, header_style: Conchula::Style.new, auto_width: auto_width,
    show_help: show_help, padding: padding).tap(&.init)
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

  it "adds lines with shift+enter and alt+enter, and names the key in its help" do
    model = write_model(show_help: true)
    Drive.press(model, "a", "shift+enter", "b", "alt+enter", "c")
    value(model).should eq "a\nb\nc"
    Conchula::Ansi.strip(model.view).should contain "shift+enter new line"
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

  it "places the cursor with a click, past the header and padding" do
    model = write_model(value: "alpha\nbeta", header: "Note", padding: {1, 0, 0, 2})
    Drive.lines(model)[2].should eq "  alpha"
    Drive.click(model, 5, 2)
    {model.@area.row, model.@area.col}.should eq({0, 3})
  end

  it "ignores presses on the header and the help" do
    model = write_model(value: "alpha\nbeta", header: "Note", show_help: true)
    Drive.click(model, 1, 0)
    Drive.click(model, 1, Drive.lines(model).size - 1)
    {model.@area.row, model.@area.col}.should eq({1, 4})
  end

  it "selects by drag, also when it leaves the text area" do
    model = write_model(value: "alpha\nbeta", header: "Note")
    left = Conchula::TUI::MouseMsg::Button::Left
    model.update(Conchula::TUI::MouseMsg.new(left, 4, 1))
    model.update(Conchula::TUI::MouseMsg.new(left, 0, 1, motion: true))
    model.@area.selected.should eq "alph"
    model.update(Conchula::TUI::MouseMsg.new(left, 0, 0, motion: true))
    model.update(Conchula::TUI::MouseMsg.new(left, 0, 0, release: true))
    model.@area.selected.should eq "alph"
  end

  it "scrolls with the wheel" do
    model = write_model(value: (0..9).join('\n'))
    Drive.resize(model, 40)
    Drive.lines(model).first.should eq "5"
    Drive.wheel(model, -1)
    Drive.lines(model).first.should eq "2"
  end
end
