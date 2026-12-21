require "./spec_helper"


describe "Gum::TUI::Renderer.rows" do
  it "counts one row a line while the width holds or grows" do
    Gum::TUI::Renderer.rows(["abcdef", "ab"], 6, 6).should eq 2
    Gum::TUI::Renderer.rows(["abcdef", "ab"], 6, 10).should eq 2
  end

  it "counts the rows reflowed lines take once the terminal narrows" do
    Gum::TUI::Renderer.rows(["abcdef", "", "abc"], 6, 4).should eq 4
    Gum::TUI::Renderer.rows(["\e[1mabcdef\e[0m"], 6, 3).should eq 2
  end
end
