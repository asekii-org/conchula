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
describe Gum::Markdown do
  Dir.glob("#{FIXTURES}/markdown/*.md").sort.each do |path|
    input = File.read(path)
    base = path.rchop(".md")
    Dir.glob("#{base}.*.ans").sort.each do |expected|
      theme = File.basename(expected, ".ans").split('.').last
      it "renders #{File.basename(path)} in #{theme} like gum" do
        cells(Gum::Markdown.markdown(input, theme)).should eq(cells(File.read(expected)))
      end
    end
  end

  it "replaces emoji shortcodes in plain 80-column text" do
    cells(Gum::Markdown.emoji("I :heart: you :nope: **b**")).should eq(cells(File.read("#{FIXTURES}/markdown/emoji.ans")))
  end

  it "highlights code in the dark theme" do
    Gum::Markdown.code("x := 1 // hi", "go").should contain("\e[38;5;210m:=\e[0m")
  end

  it "reports a missing theme with glamour's message" do
    expect_raises(Gum::Error, "unable to render: glamour: error reading file: open nope: no such file or directory") do
      Gum::Markdown.markdown("x", "nope")
    end
  end

  it "reports a mistyped theme field with Go's message" do
    path = File.tempname("theme", ".json")
    File.write(path, %({"document":{"color":1}}))
    expect_raises(Gum::Error, "json: cannot unmarshal number into Go struct field StyleConfig.document.color of type string") do
      Gum::Markdown.markdown("x", path)
    end
  ensure
    path.try { |p| File.delete?(p) }
  end
end

describe "Gum::Markdown.linkify" do
  it "links bare URLs, www hosts and email addresses as goldmark does" do
    spans = Gum::Markdown.linkify([DocUtil::Span.new("see https://x.io/a.b, www.y.org! a@b.co.")])
    spans.compact_map(&.target).should eq ["https://x.io/a.b", "http://www.y.org", "mailto:a@b.co"]
  end
end
