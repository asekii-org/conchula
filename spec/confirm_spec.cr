require "./spec_helper"

private def confirm_model(prompt = "Sure?", *, affirmative = "Yes", negative = "No", default = true) : Gum::Commands::Confirm::Model
  style = Gum::Style.new
  Gum::Commands::Confirm::Model.new(prompt: prompt, affirmative: affirmative, negative: negative, default: default,
    show_help: false, prompt_style: style, selected_style: style, unselected_style: style, padding: Drive::NO_PADDING)
end

describe Gum::Commands::Confirm::Model do
  it "submits the default answer" do
    {true, false}.each do |default|
      model = confirm_model(default: default)
      Drive.press(model, "enter").should eq Gum::TUI::QUIT
      model.confirmation?.should eq default
    end
  end

  it "answers yes with y and no with n, q and esc" do
    {"y" => true, "Y" => true, "n" => false, "N" => false, "q" => false, "esc" => false}.each do |name, answer|
      model = confirm_model(default: !answer)
      Drive.press(model, name).should eq Gum::TUI::QUIT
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
    Drive.press(model, "ctrl+c").should eq Gum::TUI::INTERRUPT
    model.confirmation?.should be_false
  end

  it "takes keys typed ahead and stops at the first answer" do
    model = confirm_model
    Drive.type_ahead(model, "\t\ry").should eq Gum::TUI::QUIT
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
end
