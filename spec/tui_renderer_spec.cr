require "./spec_helper"

describe "Conchula::TUI::Renderer.rows" do
  it "counts one row a line while the width holds or grows" do
    Conchula::TUI::Renderer.rows(["abcdef", "ab"], 6, 6).should eq 2
    Conchula::TUI::Renderer.rows(["abcdef", "ab"], 6, 10).should eq 2
  end

  it "counts the rows reflowed lines take once the terminal narrows" do
    Conchula::TUI::Renderer.rows(["abcdef", "", "abc"], 6, 4).should eq 4
    Conchula::TUI::Renderer.rows(["\e[1mabcdef\e[0m"], 6, 3).should eq 2
  end
end

describe "Conchula::TUI::Renderer.trim" do
  it "drops padding drawn in no style" do
    Conchula::TUI::Renderer.trim("Name    ").should eq "Name"
    Conchula::TUI::Renderer.trim("    ").should eq ""
    Conchula::TUI::Renderer.trim("\e[1mName\e[0m   ").should eq "\e[1mName\e[0m"
    Conchula::TUI::Renderer.trim("\e[1mName   \e[m").should eq "\e[1mName   \e[m"
  end

  it "keeps the escape sequences that end a padded line" do
    Conchula::TUI::Renderer.trim("a\e[0m  \e[0m ").should eq "a\e[0m\e[0m"
  end

  it "keeps spaces drawn in a style" do
    Conchula::TUI::Renderer.trim("\e[41m  Yes  \e[0m  ").should eq "\e[41m  Yes  \e[0m"
    Conchula::TUI::Renderer.trim("a b").should eq "a b"
  end

  it "keeps wide characters whole" do
    Conchula::TUI::Renderer.trim("日本  ").should eq "日本"
  end
end

describe Conchula::TUI::Renderer do
  it "rewinds no further than the rows a narrowed terminal keeps" do
    r, w = IO.pipe
    renderer = Conchula::TUI::Renderer.new(w)
    renderer.render("Name#{" " * 40}\n> abc#{" " * 40}")
    w.flush
    r.read_string(r.peek.size)
    renderer.@lines.should eq ["Name", "> abc"]
    Conchula::TUI::Renderer.rows(renderer.@lines, 45, 20).should eq 2
  end
end
