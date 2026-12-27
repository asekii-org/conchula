require "./spec_helper"

# Returns *s* as the style, hyperlink and character of each cell, so outputs that split styled runs differently
# compare equal; unstyled spaces carry no style.
def cells(s : String) : Array({String, String, Char})
  result = [] of {String, String, Char}
  style = ""
  link = ""
  i = 0
  while i < s.size
    if md = s.match(/\G\e\[([0-9;:]*)m/, i)
      style = md[1] == "0" ? "" : md[1]
      i += md[0].size
    elsif md = s.match(/\G\e\]8;[^;\a]*;([^\a]*)\a/, i)
      link = md[1]
      i += md[0].size
    else
      c = s[i]
      result << {c.in?(' ', '\n') && style.empty? ? "" : style, c == '\n' ? "" : link, c}
      i += 1
    end
  end
  result
end

# The fixtures were captured from gum 2.0.2. Where two palette colors are equally close to a theme color, chroma
# picks either at random (it ranges over a Go map), so 06-code and 16-code-links in tokyo-night and 16-code-links
# in dark were edited to the color the port picks.
describe Conchula::Markdown do
  Dir.glob("#{FIXTURES}/markdown/*.md").sort.each do |path|
    input = File.read(path)
    base = path.rchop(".md")
    Dir.glob("#{base}.*.ans").sort.each do |expected|
      theme = File.basename(expected, ".ans").split('.').last
      it "renders #{File.basename(path)} in #{theme} like gum" do
        cells(Conchula::Markdown.markdown(input, theme)).should eq(cells(File.read(expected)))
      end
    end
  end

  it "replaces emoji shortcodes in plain 80-column text" do
    cells(Conchula::Markdown.emoji("I :heart: you :nope: **b**")).should eq(cells(File.read("#{FIXTURES}/markdown/emoji.ans")))
  end

  it "highlights code in the dark theme" do
    Conchula::Markdown.code("x := 1 // hi", "go").should contain("\e[38;5;210m:=\e[0m")
  end

  it "reports a missing theme with glamour's message" do
    expect_raises(Conchula::Error, "unable to render: glamour: error reading file: open nope: no such file or directory") do
      Conchula::Markdown.markdown("x", "nope")
    end
  end

  it "names the file, line and field of a mistyped theme value" do
    path = File.tempname("theme", ".yml")
    File.write(path, "document:\n  margin: wide\n")
    expect_raises(Conchula::Error, "unable to render: #{path}:2: document.margin: expected a whole number") do
      Conchula::Markdown.markdown("x", path)
    end
  ensure
    path.try { |p| File.delete?(p) }
  end

  it "bundles the Charm themes" do
    %w[charm-panther charm-snow-leopard].each do |theme|
      Conchula::Markdown.markdown("# x", theme).should contain("\e[")
    end
  end
end
