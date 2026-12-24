require "./spec_helper"
require "compress/gzip"

describe "Conchula::Commands::Pager.file" do
  it "reads the file a path names" do
    path = File.tempname("pager", ".md")
    File.write(path, "# Hi\n")
    Conchula::Commands::Pager.file(path).should eq("# Hi\n")
  ensure
    File.delete(path) if path && File.exists?(path)
  end

  it "gunzips .gz files" do
    path = File.tempname("pager", ".1.gz")
    File.open(path, "w") { |f| Compress::Gzip::Writer.open(f, &.print(".TH X 1\n")) }
    Conchula::Commands::Pager.file(path).should eq(".TH X 1\n")
  ensure
    File.delete(path) if path && File.exists?(path)
  end

  it "returns nil for text that names no file" do
    Conchula::Commands::Pager.file("just some text").should be_nil
    Conchula::Commands::Pager.file(Dir.tempdir).should be_nil
    Conchula::Commands::Pager.file("a\nb").should be_nil
  end

  it "reports gzip data it cannot read" do
    path = File.tempname("pager", ".gz")
    File.write(path, "x")
    expect_raises(Conchula::Error, "unable to read #{path}: invalid gzip data") { Conchula::Commands::Pager.file(path) }
  ensure
    File.delete(path) if path && File.exists?(path)
  end
end

describe "Conchula::Commands::Pager.overlay" do
  it "draws the box over the middle of the screen" do
    base = (1..5).map { |i| "row#{i}-----" }.join('\n')
    out = Conchula::Commands::Pager.overlay(base, "AB\nCD", 10, 5)
    lines = out.split('\n').map { |l| Conchula::Ansi.strip(l) }
    lines[1].should eq("row2AB---")
    lines[2].should eq("row3CD---")
    lines[0].should eq("row1-----")
  end

  it "cuts a box taller than the screen" do
    out = Conchula::Commands::Pager.overlay("a\nb", "1\n2\n3\n4", 4, 2)
    out.split('\n').size.should eq(2)
  end
end

private def pager_model(src : String, *, rendered = false, wrap = true, mode = Conchula::Commands::Pager::CodeMode::Wrap,
                        width = 40, height = 14) : Conchula::Commands::Pager::Model
  viewport = Conchula::Widgets::Viewport.new(0, 0)
  viewport.style = Conchula::Style.new.border(Conchula::Border::ROUNDED).padding(0, 1)
  model = Conchula::Commands::Pager::Model.new(viewport, src, Conchula::Commands::Pager.renderer(src), rendered: rendered,
    show_line_numbers: true, line_number_style: Conchula::Style.new, soft_wrap: wrap, match_style: Conchula::Style.new.bold,
    match_highlight_style: Conchula::Style.new.reverse, code_mode: mode)
  model.update(Conchula::TUI::ResizeMsg.new(width, height))
  model
end

private def press(model : Conchula::Commands::Pager::Model, *keys : String) : Conchula::TUI::Cmd?
  cmd = nil
  keys.each do |k|
    name = k.split('+').last
    key = if k.size == 1
            Conchula::TUI::Key.char(k[0])
          elsif !k.includes?('+') || name.size > 1
            Conchula::TUI::Key.new(name, ctrl: k.includes?("ctrl+"), alt: k.includes?("alt+"))
          else
            Conchula::TUI::Key.new(name.downcase, alt: true, shift: k.includes?("shift+"))
          end
    cmd = model.update(Conchula::TUI::KeyMsg.new(key))
  end
  cmd
end

private def type(model : Conchula::Commands::Pager::Model, text : String) : Nil
  text.each_char { |c| press(model, c.to_s) }
  press(model, "enter")
end

private def screen(model : Conchula::Commands::Pager::Model) : String
  Conchula::Ansi.strip(model.view)
end

CODE_DOC = "# Title\n\nSome text.\n\n```crystal\n" +
           (1..12).map { |i| "line #{i} of code that is rather long and goes on" }.join('\n') + "\n```\n\nafter (a word) end\n"

describe Conchula::Commands::Pager::Model do
  it "moves and selects with Kakoune's keys" do
    model = pager_model("alpha beta\ngamma delta\nepsilon\n")
    press(model, "w")
    model.selected.should eq(["alpha "])
    press(model, "j", "x")
    model.selected.should eq(["gamma delta\n"])
    press(model, "%", "s")
    type(model, "\\w+a")
    model.selected.should eq(%w(alpha beta gamma delta))
  end

  it "searches in Kakoune's regex dialect and moves to the next match" do
    model = pager_model("one fit\ntwo fit\nthree fit\n")
    press(model, "/")
    type(model, "f.t")
    model.selected.should eq(["fit"])
    press(model, "n", "x")
    model.selected.should eq(["two fit\n"])
    press(model, "alt+n", "x")
    model.selected.should eq(["one fit\n"])
  end

  it "takes counts, goto and pending character keys" do
    model = pager_model("a\nb\nc (x y) d\ne\n")
    press(model, "3", "g", "x")
    model.selected.should eq(["c (x y) d\n"])
    press(model, ";", "g", "h", "f", "(", "alt+i", "b")
    model.selected.should eq(["x y"])
    press(model, "g", "e", "x")
    model.selected.should eq(["e\n"])
  end

  it "reports what goes wrong in the footer instead of raising" do
    model = pager_model("text\n")
    press(model, "/")
    type(model, "(")
    screen(model).lines.last.should_not contain("hjkl")
    press(model, "/")
    type(model, "nowhere")
    screen(model).lines.last.should_not contain("hjkl")
    press(model, "j")
    screen(model).lines.last.should contain("hjkl")
  end

  it "keeps code lines whole and cuts them with … in cut mode" do
    model = pager_model(CODE_DOC, rendered: true, mode: Conchula::Commands::Pager::CodeMode::Cut)
    lines = screen(model).lines
    lines.count(&.includes?("line 1 of code")).should eq(1)
    lines.find!(&.includes?("line 1 of code")).should contain("…")
  end

  it "wraps code lines with the block's indent in wrap mode" do
    model = pager_model(CODE_DOC, rendered: true)
    lines = screen(model).lines
    first = lines.index!(&.includes?("line 1 of code"))
    indent = lines[first].index!("line")
    lines[first + 1][indent - 1].should eq(' ')
    lines[first + 1][indent].should_not eq(' ')
  end

  it "scrolls a code block sideways to the cursor in scroll mode" do
    model = pager_model(CODE_DOC, rendered: true, mode: Conchula::Commands::Pager::CodeMode::Scroll)
    screen(model).should_not contain("goes on")
    press(model, "/")
    type(model, "goes on")
    model.selected.should eq(["goes on"])
    screen(model).should contain("goes on")
  end

  it "boxes long code blocks and follows the cursor into them" do
    model = pager_model(CODE_DOC, rendered: true, mode: Conchula::Commands::Pager::CodeMode::Box, height: 18)
    screen(model).should contain("── 1–")
    screen(model).should_not contain("line 9 ")
    press(model, "/")
    type(model, "line 9 ")
    screen(model).should contain("line 9 ")
    screen(model).should_not contain("line 1 ")
  end

  it "keeps searching the code a mode hides" do
    model = pager_model(CODE_DOC, rendered: true, mode: Conchula::Commands::Pager::CodeMode::Cut)
    press(model, "/")
    type(model, "goes on")
    model.selected.should eq(["goes on"])
  end

  it "cycles code modes, wrapping and the raw view, keeping the cursor's line" do
    model = pager_model("one\ntwo\nthree\n", rendered: false)
    press(model, "2", "g", "alt+c")
    screen(model).should contain("code blocks: cut")
    press(model, "ctrl+w", "x")
    model.selected.should eq(["two\n"])
  end

  it "runs pager commands from the prompt" do
    model = pager_model(CODE_DOC, rendered: true)
    press(model, ":")
    type(model, "code cut")
    screen(model).lines.count(&.includes?("line 1 of code")).should eq(1)
    press(model, ":")
    type(model, "4")
    press(model, "x")
    model.selected.should eq(["  Some text.\n"])
    press(model, ":")
    press(model, "q")
    press(model, "enter").should_not be_nil
  end

  it "completes commands and shows what they take" do
    model = pager_model(CODE_DOC, rendered: true)
    press(model, ":", "c", "o", "tab")
    screen(model).should contain(":code ")
    screen(model).should contain("code [wrap|cut|scroll|box]")
    press(model, "s", "tab")
    screen(model).should contain(":code scroll ")
    press(model, "esc", ":")
    type(model, "nope")
    screen(model).should contain("unknown command: nope")
  end

  it "goes to content lines past wrapped ones" do
    model = pager_model("short\n" + "long " * 20 + "\nthird\nfourth\n")
    press(model, "3", "g", "x")
    model.selected.should eq(["third\n"])
    press(model, ":")
    type(model, "4")
    press(model, "x")
    model.selected.should eq(["fourth\n"])
  end

  it "copies content lines without wrapping breaks or code indent" do
    model = pager_model("short\n" + "long " * 20 + "\nthird\n")
    press(model, "%")
    model.copied.should eq("short\n" + "long " * 20 + "\nthird\n")
    model = pager_model(CODE_DOC, rendered: true)
    press(model, "/")
    type(model, "line 2 ")
    press(model, "x")
    model.copied.should eq("line 2 of code that is rather long and goes on\n")
  end

  it "keeps the cursor on its line while cycling code modes in a document" do
    model = pager_model(CODE_DOC, rendered: true)
    press(model, "/")
    type(model, "line 11 ")
    press(model, "alt+c", "x")
    model.selected[0].should contain("line 11 ")
    press(model, "alt+c", "alt+c", "x")
    model.selected[0].should contain("line 11 ")
  end

  it "places the cursor with a click and selects with a drag" do
    model = pager_model("one two three\nfour five six\n")
    # The frame takes a column and the padding one more, then the gutter seven.
    model.update(Conchula::TUI::MouseMsg.new(:left, 13, 1))
    model.selected.should eq(["t"])
    model.update(Conchula::TUI::MouseMsg.new(:left, 12, 2, motion: true))
    model.selected.should eq(["two three\nfour"])
  end

  it "scrolls the help pane and closes it" do
    model = pager_model("text\n", height: 10)
    press(model, "f1")
    screen(model).should contain("Move")
    screen(model).should contain("j/k scroll")
    press(model, "j")
    screen(model).should_not contain("Move")
    press(model, "q").should be_nil
    screen(model).should_not contain("j/k scroll")
    press(model, "q").should_not be_nil
  end
end

describe "Conchula::Commands::Pager.paint" do
  it "draws styles over columns and pads past the end" do
    painted = Conchula::Commands::Pager.paint("abc", [Conchula::Commands::Pager::Paint.new(1, 2, Conchula::Style.new.reverse),
                                                      Conchula::Commands::Pager::Paint.new(3, 4, Conchula::Style.new.bold)])
    Conchula::Ansi.strip(painted).should eq("abc ")
    painted.should contain("\e[7mb")
  end
end

describe "Conchula::Commands::Pager.byte_at" do
  it "finds the character covering a column" do
    Conchula::Commands::Pager.byte_at("a界b", 0).should eq(0)
    Conchula::Commands::Pager.byte_at("a界b", 2).should eq(1)
    Conchula::Commands::Pager.byte_at("a界b", 3).should eq(4)
    Conchula::Commands::Pager.byte_at("a界b", 9).should eq(5)
  end
end

describe Conchula::Commands::Pager::CommandTable do
  table = Conchula::Commands::Pager::CommandTable.new
  ran = [] of Array(String)
  record_run = ->(args : Array(String)) : Conchula::TUI::Cmd? { ran << args; nil }
  table << Conchula::Commands::Pager::CommandSpec.new("fold", "[box|full]", "fold", record_run, choices: %w(box full))
  table << Conchula::Commands::Pager::CommandSpec.new("full", "", "full", record_run)
  table << Conchula::Commands::Pager::CommandSpec.new("quit", "", "quit", record_run, aliases: %w(q))

  it "runs a command by name or alias with its arguments" do
    ran.clear
    table.run("fold box 3")
    table.run("q")
    ran.should eq([["box", "3"], [] of String])
    expect_raises(Conchula::Commands::Pager::CommandError, "unknown command: nope") { table.run("nope") }
  end

  it "completes names and choices as far as they agree" do
    table.complete("f").should eq("f")
    table.complete("fo").should eq("fold ")
    table.complete("fold f").should eq("fold full ")
    table.complete("q").should eq("quit ")
    table.complete("fold box 3").should eq("fold box 3")
  end

  it "hints at the commands and choices left" do
    table.hint("f").should eq("fold full")
    table.hint("fol").should eq("fold [box|full] — fold")
    table.hint("fold b").should eq("box")
    table.hint("x").should eq("no command starts with x")
  end
end

describe "Conchula::Commands::Pager::Model focus" do
  it "hides the cursor while unfocused and keeps real selections" do
    model = pager_model("alpha\nbeta\n")
    model.view.should contain "\e[7m"
    model.focused = false
    model.view.should_not contain "\e[7m"
    press(model, "x")
    model.view.should contain "\e[1m"
    model.focused = true
    model.view.should contain "\e[7m"
  end
end
