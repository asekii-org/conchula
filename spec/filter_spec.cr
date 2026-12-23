require "./spec_helper"

private def filter_model(*texts : String, height = 10, limit = 1, reverse = false) : Gum::Commands::Filter::Model
  options = texts.to_a
  style = Gum::Style.new
  Gum::Commands::Filter::Model.new(Gum::Widgets::TextInput.new, Gum::Widgets::Viewport.new(height, 40),
    choices: options.to_h { |o| {o, o} }, filtering: options,
    matches: Gum::Commands::Filter::Model.match_all(options), indicator: "•", header: "",
    styles: Gum::Commands::Filter::Model::Styles.new(style, style, style, style, style, style, style),
    selected_prefix: "", unselected_prefix: "", height: height, padding: {0, 0, 0, 0}, limit: limit,
    reverse: reverse, fuzzy: true, sort: true, strict: true, show_help: false).tap(&.init)
end

private def texts(model) : Array(String)
  model.matches.map(&.str)
end

describe Gum::Commands::Filter::Model do
  it "keeps the cursor in view at both ends" do
    {false, true}.each do |reverse|
      model = filter_model("a", "b", "c", "d", "e", "f", "g", "h", height: 3, reverse: reverse)
      Drive.press(model, "esc")
      Drive.lines(model) # the program renders after every key, which fills the viewport
      {"G" => 7, "g" => 0}.each do |name, index|
        Drive.press(model, name)
        model.cursor.should eq index
        Drive.lines(model).any?(&.includes?("•")).should be_true
      end
    end
  end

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

  it "ranks the closest match first" do
    model = filter_model("xxabc", "xabc", "abc")
    Drive.type_ahead(model, "abc")
    texts(model).should eq %w(abc xabc xxabc)
  end

  it "submits the match under the cursor" do
    model = filter_model("apple", "banana", "bandana")
    Drive.type_ahead(model, "ban\e[B\rx").should eq Gum::TUI::QUIT
    model.submitted?.should be_true
    model.matches[model.cursor].str.should eq texts(model)[1]
  end

  it "has no matches for text that fits nothing, and recovers" do
    model = filter_model("apple", "banana")
    Drive.press(model, "z")
    texts(model).should be_empty
    Drive.press(model, "down", "up", "tab")
    model.selected.should be_empty
    Drive.press(model, "backspace")
    texts(model).should eq %w(apple banana)
  end

  it "stops selecting at the limit" do
    model = filter_model("a", "b", "c", limit: 2)
    Drive.press(model, "tab", "tab", "tab", "tab")
    model.selected.size.should be <= 2
    Drive.press(model, "ctrl+a", "ctrl+a")
    model.selected.size.should be <= 2
  end

  it "keeps selections while the query changes" do
    model = filter_model("apple", "banana", limit: 2)
    Drive.press(model, "tab")
    Drive.paste(model, "ban")
    texts(model).should eq %w(banana)
    model.selected.keys.should eq %w(apple)
  end

  it "leaves without submitting on ctrl+c and on a second esc" do
    model = filter_model("a")
    Drive.press(model, "ctrl+c").should eq Gum::TUI::INTERRUPT
    model.submitted?.should be_false
    model = filter_model("a")
    Drive.press(model, "esc").should_not eq Gum::TUI::QUIT
    Drive.press(model, "esc").should eq Gum::TUI::QUIT
    model.submitted?.should be_false
  end

  it "moves up from the bottom when reversed" do
    model = filter_model("a", "b", "c", reverse: true)
    Drive.press(model, "up")
    model.cursor.should eq 1
    Drive.press(model, "down")
    model.cursor.should eq 0
  end

  it "shows wide matches in a narrow window" do
    model = filter_model("日本語", "中文")
    Drive.resize(model, 8, 10)
    Drive.paste(model, "本")
    texts(model).should eq %w(日本語)
    Drive.lines(model).join.should contain "日本語"
  end

  it "counts preselected options towards the limit" do
    model = filter_model("a", "b", "c", "d", limit: 2)
    model.preselect(%w(a b))
    Drive.press(model, "down", "down", "tab")
    model.selected.keys.should eq %w(a b)
  end

  it "preselects every option up to the limit with *" do
    model = filter_model("a", "b", "c", limit: 2)
    model.preselect(%w(*))
    model.selected.keys.should eq %w(a b)
  end

  it "only moves the cursor to a preselected option when one can be chosen" do
    model = filter_model("a", "b", "c")
    model.preselect(%w(b))
    model.cursor.should eq 1
    model.selected.should be_empty
  end
end
