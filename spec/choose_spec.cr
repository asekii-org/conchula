require "./spec_helper"

private def choose_model(*texts : String) : Gum::Commands::Choose::Model
  items = texts.map { |t| Gum::Commands::Choose::Item.new(t) }.to_a
  pager = Gum::Widgets::Paginator.new
  pager.per_page = 10
  Gum::Commands::Choose::Model.new(items, index: 0, current_order: 0, num_selected: 0, height: 10, limit: items.size,
    paginator: pager, padding: {0, 0, 0, 0}, cursor: "> ", header: "", selected_prefix: "✓ ",
    unselected_prefix: "• ", cursor_prefix: "• ", cursor_style: Gum::Style.new, header_style: Gum::Style.new,
    item_style: Gum::Style.new, selected_item_style: Gum::Style.new, show_help: false, toggle: true,
    toggle_all: true)
end

private def key(model, char : Char) : Nil
  model.update(Gum::TUI::KeyMsg.new(Gum::TUI::Key.char(char)))
end

describe Gum::Commands::Choose::Model do
  it "toggles the item under the cursor with space, as typed" do
    model = choose_model("a", "b")
    key(model, ' ')
    model.items.map(&.selected?).should eq [true, false]
    key(model, 'x')
    model.items.map(&.selected?).should eq [false, false]
  end
end
