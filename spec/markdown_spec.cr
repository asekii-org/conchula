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

  it "reports a mistyped theme field with Go's message" do
    path = File.tempname("theme", ".json")
    File.write(path, %({"document":{"color":1}}))
    expect_raises(Conchula::Error, "json: cannot unmarshal number into Go struct field StyleConfig.document.color of type string") do
      Conchula::Markdown.markdown("x", path)
    end
  ensure
    path.try { |p| File.delete?(p) }
  end
end

describe "Conchula::Markdown.linkify" do
  it "links bare URLs, www hosts and email addresses as goldmark does" do
    spans = Conchula::Markdown.linkify([DocUtil::Span.new("see https://x.io/a.b, www.y.org! a@b.co.")])
    spans.compact_map(&.target).should eq ["https://x.io/a.b", "http://www.y.org", "mailto:a@b.co"]
  end
end

describe "Conchula::Markdown::Renderer#layout" do
  doc = "Prose.\n\n```\n#{"x" * 50}\nshort\n```\n\n> ```\n> #{"q" * 50}\n> ```\n"

  it "wraps code at its room, each row led by the block's indent" do
    styles = Conchula::Markdown.styles("dark")
    layout = Conchula::Markdown::Renderer.new(styles, 40, fit: :wrap).layout(Conchula::Markdown.parse(doc))
    rows = layout.text.split('\n').map { |l| Conchula::Ansi.strip(l) }
    rows.each { |r| Conchula::Ansi.width(r).should be <= 40 }
    code = rows.select(&.includes?('x'))
    code.size.should eq(2)
    code.each(&.starts_with?("    x").should(be_true))
    rows.select(&.includes?('q')).each(&.starts_with?("  │   q").should(be_true))
    layout.blocks.map(&.lines.size).should eq([2, 1])
  end

  it "keeps code lines whole and locates their rows" do
    styles = Conchula::Markdown.styles("dark")
    layout = Conchula::Markdown::Renderer.new(styles, 40, fit: :keep).layout(Conchula::Markdown.parse(doc))
    rows = layout.text.split('\n')
    block = layout.blocks.first
    block.lines.map(&.width).should eq([50, 5])
    block.lines.each { |l| Conchula::Ansi.strip(rows[l.row]).should eq(Conchula::Ansi.strip(l.prefix) + Conchula::Ansi.strip(l.code) + " " * Math.max(0, l.room - l.width)) }
    block.max_x.should eq(50 - block.lines.first.room)
  end

  it "flows code at a width of 0" do
    styles = Conchula::Markdown.styles("dark")
    layout = Conchula::Markdown::Renderer.new(styles, 0, fit: :wrap).layout(Conchula::Markdown.parse(doc))
    layout.blocks.should be_empty
    layout.text.should eq(Conchula::Markdown.render(Conchula::Markdown.parse(doc), styles, 0))
  end

  it "flows code when the text holds the placeholder itself" do
    styles = Conchula::Markdown.styles("dark")
    source = "A \u{E000} glyph.\n\n```\ncode\n```\n"
    layout = Conchula::Markdown::Renderer.new(styles, 40, fit: :keep).layout(Conchula::Markdown.parse(source))
    layout.blocks.should be_empty
    layout.text.should eq(Conchula::Markdown.render(Conchula::Markdown.parse(source), styles, 40))
  end
end

describe Conchula::Markdown::WrapWriter do
  it "reopens underline colors after a line break" do
    {
      "4;58:2::1:2:3" => "4;58:2::1:2:3",
      "4;58:2:1:2:3"  => "4;58:2::1:2:3",
      "4;58;2;1;2;3"  => "4;58:2::1:2:3",
      "4;58;5;9"      => "4;58:5:9",
      "38:2::1:2:3;1" => "1;38;2;1;2;3",
    }.each do |given, reopened|
      io = IO::Memory.new
      Conchula::Markdown::WrapWriter.new(io) << "\e[#{given}ma\nb"
      io.to_s.should eq "\e[#{given}ma\e[m\n\e[#{reopened}mb"
    end
  end
end
