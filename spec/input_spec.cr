require "./spec_helper"

private def input_model(*, value = "", prompt = "> ", placeholder = "", char_limit = 0, width = 0, auto_width = true) : Conchula::Commands::Input::Model
  input = Conchula::Widgets::TextInput.new
  input.prompt = prompt
  input.placeholder = placeholder
  input.char_limit = char_limit
  input.width = width
  input.value = value
  Conchula::Commands::Input::Model.new(input, header: "", header_style: Conchula::Style.new, padding: Drive::NO_PADDING,
    auto_width: auto_width, show_help: false).tap(&.init)
end

private def value(model) : String
  model.@input.value
end

describe Conchula::Commands::Input::Model do
  it "cuts a wide placeholder at the width" do
    {12 => "> 名前を入力", 5 => "> 名前を", 4 => "> 名前"}.each do |width, line|
      model = input_model(placeholder: "名前を入力", width: width, auto_width: false)
      Drive.lines(model).first.should eq line
    end
  end

  it "draws no control characters for a placeholder" do
    {"", "name", "名前を入力"}.each do |placeholder|
      model = input_model(placeholder: placeholder, width: 10, auto_width: false)
      Conchula::Ansi.strip(model.view).delete('\n').each_char.any?(&.control?).should be_false
    end
  end

  it "submits the typed text" do
    model = input_model
    Drive.press(model, "h", "i", "enter").should eq Conchula::TUI::QUIT
    model.submitted?.should be_true
    value(model).should eq "hi"
  end

  it "leaves without submitting on esc and ctrl+c" do
    {"esc" => Conchula::TUI::QUIT, "ctrl+c" => Conchula::TUI::INTERRUPT}.each do |name, cmd|
      model = input_model(value: "x")
      Drive.press(model, name).should eq cmd
      model.submitted?.should be_false
    end
  end

  it "takes text and enter typed ahead" do
    model = input_model
    Drive.type_ahead(model, "héllo\rrest").should eq Conchula::TUI::QUIT
    model.submitted?.should be_true
    value(model).should eq "héllo"
  end

  it "pastes several lines as one without submitting" do
    model = input_model
    Drive.paste(model, "a\nb")
    model.submitted?.should be_false
    value(model).should eq "a b"
  end

  it "stops at the character limit" do
    model = input_model(char_limit: 3)
    Drive.paste(model, "日本語文")
    value(model).should eq "日本語"
  end

  it "fits the window it is resized to" do
    model = input_model(value: "abcdefghijklmnopqrstuvwxyz")
    {20, 10, 40}.each do |width|
      Drive.resize(model, width)
      Drive.widest(model).should be <= width
    end
  end

  it "fits wide characters in the window" do
    model = input_model(value: "日本語日本語日本語日本語")
    Drive.resize(model, 11)
    Drive.widest(model).should be <= 11
    value(model).should eq "日本語日本語日本語日本語"
  end

  it "keeps a width that was asked for" do
    model = input_model(width: 12, auto_width: false)
    Drive.resize(model, 80)
    model.@input.width.should eq 12
  end

  it "still scrolls the text when the window is narrower than the prompt" do
    model = input_model(value: "a long value", prompt: "name> ")
    Drive.resize(model, 5)
    Drive.widest(model).should be <= "name> ".size + 2
  end
end
