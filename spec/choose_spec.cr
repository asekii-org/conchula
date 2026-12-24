require "./spec_helper"

private def choose_model(texts : Enumerable(String), *, limit : Int32 = texts.size, height = 10, index = 0) : Conchula::Commands::Choose::Model
  items = texts.map { |t| Conchula::Commands::Choose::Item.new(t) }.to_a
  pager = Conchula::Widgets::Paginator.new
  pager.per_page = height
  pager.total_items = items.size
  pager.page = index // height
  Conchula::Commands::Choose::Model.new(items, index: index, current_order: 0, num_selected: 0, height: height, limit: limit,
    paginator: pager, padding: Drive::NO_PADDING, cursor: "> ", header: "", selected_prefix: "✓ ",
    unselected_prefix: "• ", cursor_prefix: "• ", cursor_style: Conchula::Style.new, header_style: Conchula::Style.new,
    item_style: Conchula::Style.new, selected_item_style: Conchula::Style.new, show_help: false, toggle: true,
    toggle_all: true)
end

private def chosen(model) : Array(String)
  model.items.select(&.selected?).sort_by(&.order).map(&.text)
end

private def current(model) : String?
  Drive.lines(model).find(&.starts_with?("> ")).try(&.lchop("> ").lchop("• ").lchop("✓ "))
end

describe Conchula::Commands::Choose::Model do
  it "toggles the item under the cursor with space, as typed" do
    model = choose_model(%w(a b))
    Drive.press(model, " ")
    chosen(model).should eq %w(a)
    Drive.press(model, "x")
    chosen(model).should be_empty
  end

  it "submits the item under the cursor when only one can be chosen" do
    model = choose_model(%w(a b c), limit: 1)
    Drive.press(model, "down", "enter").should eq Conchula::TUI::QUIT
    model.submitted?.should be_true
    chosen(model).should eq %w(b)
  end

  it "starts on the preselected item, on its page" do
    model = choose_model(%w(a b c d e), limit: 1, height: 2, index: 3)
    current(model).should eq "d"
    Drive.press(model, "enter")
    chosen(model).should eq %w(d)
  end

  it "stops selecting at the limit" do
    model = choose_model(%w(a b c), limit: 2)
    Drive.press(model, "x", "down", "x", "down", "x")
    chosen(model).should eq %w(a b)
  end

  it "keeps the order items were chosen in" do
    model = choose_model(%w(a b c))
    Drive.press(model, "G", "x", "g", "x")
    chosen(model).should eq %w(c a)
  end

  it "selects all items, then none" do
    model = choose_model(%w(a b c))
    Drive.press(model, "a")
    chosen(model).should eq %w(a b c)
    Drive.press(model, "a")
    chosen(model).should be_empty
  end

  it "wraps around both ends" do
    model = choose_model(%w(a b c), height: 2)
    Drive.press(model, "up")
    current(model).should eq "c"
    Drive.press(model, "down")
    current(model).should eq "a"
  end

  it "moves by pages and stops at the last item" do
    model = choose_model(%w(a b c d e), height: 2)
    Drive.press(model, "right")
    current(model).should eq "c"
    Drive.press(model, "right", "right")
    current(model).should eq "e"
    Drive.press(model, "left")
    current(model).should eq "c"
  end

  it "leaves without submitting on esc and ctrl+c" do
    {"esc" => Conchula::TUI::QUIT, "ctrl+c" => Conchula::TUI::INTERRUPT}.each do |name, cmd|
      model = choose_model(%w(a b))
      Drive.press(model, name).should eq cmd
      model.submitted?.should be_false
    end
  end

  it "takes keys typed ahead" do
    model = choose_model(%w(a b c), limit: 1)
    Drive.type_ahead(model, "j\e[B\rk").should eq Conchula::TUI::QUIT
    chosen(model).should eq %w(c)
  end

  it "ignores pasted text and keeps its place across resizes" do
    model = choose_model(["日本", "語"])
    Drive.press(model, "down")
    Drive.paste(model, "x")
    Drive.resize(model, 4)
    chosen(model).should be_empty
    current(model).should eq "語"
  end
end
