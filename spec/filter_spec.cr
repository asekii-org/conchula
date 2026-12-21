require "./spec_helper"

private def filter_model(*texts : String, height = 10) : Gum::Commands::Filter::Model
  options = texts.to_a
  style = Gum::Style.new
  Gum::Commands::Filter::Model.new(Gum::Widgets::TextInput.new, Gum::Widgets::Viewport.new(height, 40),
    choices: options.to_h { |o| {o, o} }, filtering: options,
    matches: Gum::Commands::Filter::Model.match_all(options), indicator: "•", header: "",
    styles: Gum::Commands::Filter::Model::Styles.new(style, style, style, style, style, style, style),
    selected_prefix: "", unselected_prefix: "", height: height, padding: {0, 0, 0, 0}, limit: 1,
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

  it "keeps its asked height across resizes" do
    model = filter_model(*Tuple(String, String, String).from(%w(a b c)), height: 6)
    model.update(Gum::TUI::ResizeMsg.new(60, 20))
    first = model.@viewport.height
    3.times { model.update(Gum::TUI::ResizeMsg.new(50, 18)) }
    model.@viewport.height.should eq first
    first.should be > 0
  end
end
