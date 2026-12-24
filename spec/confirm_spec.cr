require "./spec_helper"

private def confirm_model(prompt = "Sure?", *, affirmative = "Yes", negative = "No", default = true,
                          button = Conchula::Style.new, padding = Drive::NO_PADDING) : Conchula::Commands::Confirm::Model
  style = Conchula::Style.new
  Conchula::Commands::Confirm::Model.new(prompt: prompt, affirmative: affirmative, negative: negative, default: default,
    show_help: false, prompt_style: style, selected_style: button, unselected_style: button, padding: padding)
end

describe Conchula::Commands::Confirm::Model do
  it "submits the default answer" do
    {true, false}.each do |default|
      model = confirm_model(default: default)
      Drive.press(model, "enter").should eq Conchula::TUI::QUIT
      model.confirmation?.should eq default
    end
  end

  it "answers yes with y and no with n, q and esc" do
    {"y" => true, "Y" => true, "n" => false, "N" => false, "q" => false, "esc" => false}.each do |name, answer|
      model = confirm_model(default: !answer)
      Drive.press(model, name).should eq Conchula::TUI::QUIT
      model.confirmation?.should eq answer
    end
  end

  it "switches the answer with arrows and tab" do
    %w(left right h l tab shift+tab).each do |name|
      model = confirm_model
      Drive.press(model, name)
      model.confirmation?.should be_false
      Drive.press(model, name)
      model.confirmation?.should be_true
    end
  end

  it "keeps the only answer when there is no negative one" do
    model = confirm_model(negative: "")
    Drive.press(model, "tab")
    model.confirmation?.should be_true
  end

  it "interrupts with ctrl+c" do
    model = confirm_model
    Drive.press(model, "ctrl+c").should eq Conchula::TUI::INTERRUPT
    model.confirmation?.should be_false
  end

  it "takes keys typed ahead and stops at the first answer" do
    model = confirm_model
    Drive.type_ahead(model, "\t\ry").should eq Conchula::TUI::QUIT
    model.confirmation?.should be_false
  end

  it "ignores pasted text and resizes" do
    model = confirm_model
    Drive.paste(model, "n").should be_nil
    Drive.resize(model, 5).should be_nil
    model.confirmation?.should be_true
  end

  it "shows a wide prompt and both answers" do
    text = Drive.lines(confirm_model("削除しますか？", affirmative: "はい", negative: "いいえ")).join('\n')
    text.should contain "削除しますか？"
    text.should contain "はい"
    text.should contain "いいえ"
  end

  it "answers with the clicked button" do
    {0 => true, 2 => true, 3 => false, 4 => false}.each do |x, answer|
      model = confirm_model(default: !answer)
      Drive.click(model, x, 2).should eq Conchula::TUI::QUIT
      model.confirmation?.should eq answer
    end
  end

  it "finds wide buttons inside padding, but not in their margins" do
    button = Conchula::Style.new.padding(0, 1).margin(1, 1)
    model = confirm_model("a\nb", affirmative: "はい", negative: "いいえ", button: button, padding: {1, 0, 0, 2})
    row = Drive.lines(model).index!(&.includes?("はい"))
    {2, 9, 10, 19}.each { |x| Drive.click(model, x, row).should be_nil }
    Drive.click(model, 3, row - 1).should be_nil
    Drive.click(model, 11, row).should eq Conchula::TUI::QUIT
    model.confirmation?.should be_false
  end

  it "ignores a press on one button released on the other" do
    model = confirm_model
    model.update(Conchula::TUI::MouseMsg.new(:left, 0, 2))
    model.update(Conchula::TUI::MouseMsg.new(:left, 3, 2, release: true)).should be_nil
    model.confirmation?.should be_true
  end

  it "ignores clicks beside a lone button" do
    model = confirm_model(negative: "")
    {3, 4}.each { |x| Drive.click(model, x, 2).should be_nil }
    Drive.click(model, 2, 2).should eq Conchula::TUI::QUIT
    model.confirmation?.should be_true
  end

  it "shows a hand on the buttons only" do
    model = confirm_model
    model.view
    shapes = (0...5).flat_map { |y| (0...40).map { |x| model.pointer_shape(x, y) } }
    shapes.should contain Tesserula::PointerShape::Pointer
    model.pointer_shape(0, 0).should eq Tesserula::PointerShape::Default
  end
end
