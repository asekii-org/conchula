require "./spec_helper"

private def filter_model(*texts : String) : Gum::Commands::Filter::Model
  options = texts.to_a
  style = Gum::Style.new
  Gum::Commands::Filter::Model.new(Gum::Widgets::TextInput.new, Gum::Widgets::Viewport.new(10, 40),
    choices: options.to_h { |o| {o, o} }, filtering: options,
    matches: Gum::Commands::Filter::Model.match_all(options), indicator: "•", header: "",
    styles: Gum::Commands::Filter::Model::Styles.new(style, style, style, style, style, style, style),
    selected_prefix: "", unselected_prefix: "", height: 10, padding: {0, 0, 0, 0}, limit: 1,
    reverse: false, fuzzy: true, sort: true, strict: true, show_help: false).tap(&.init)
end

private def texts(model) : Array(String)
  model.matches.map(&.str)
end

describe Gum::Commands::Filter::Model do
  it "filters on typed text" do
    model = filter_model("uber", "über")
    model.update(Gum::TUI::KeyMsg.new(Gum::TUI::Key.char('ü')))
    texts(model).should eq ["über"]
  end

  it "filters on pasted text" do
    model = filter_model("uber", "über")
    model.update(Gum::TUI::PasteMsg.new("üb"))
    texts(model).should eq ["über"]
  end

  it "filters on text pasted from the clipboard" do
    model = filter_model("apple", "banana")
    model.update(Gum::Widgets::TextInput::ClipboardMsg.new("ban"))
    texts(model).should eq ["banana"]
  end
end
