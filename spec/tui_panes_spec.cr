require "./spec_helper"

private class Fake < Gum::TUI::Model
  getter name : String
  getter msgs = [] of Gum::TUI::Msg
  getter? has_focus = false
  property reply : Gum::TUI::Cmd? = nil
  @width = 0
  @height = 0

  def initialize(@name : String)
  end

  def update(msg : Gum::TUI::Msg) : Gum::TUI::Cmd?
    @msgs << msg
    if msg.is_a?(Gum::TUI::ResizeMsg)
      @width = msg.width
      @height = msg.height
    end
    reply
  end

  def view : String
    Array.new(@height) { |i| i == 0 ? "#{@name} #{@width}x#{@height}" : @name }.join('\n')
  end

  def focused=(value : Bool) : Nil
    @has_focus = value
  end

  def keys : Array(String)
    msgs.compact_map { |m| m.as?(Gum::TUI::KeyMsg).try(&.to_s) }
  end

  def mice : Array(Gum::TUI::MouseMsg)
    msgs.compact_map(&.as?(Gum::TUI::MouseMsg))
  end
end

private class Answer < Gum::TUI::Msg
end

private def key(name : String, ctrl = false) : Gum::TUI::KeyMsg
  Gum::TUI::KeyMsg.new(Gum::TUI::Key.new(name, ctrl: ctrl))
end

private def prefix : Gum::TUI::KeyMsg
  key("@", ctrl: true)
end

# Runs *cmd* and feeds what it answers back, as `Program` would, without its fibers.
private def settle(panes : Gum::TUI::Panes, cmd : Gum::TUI::Cmd?) : Symbol?
  queue = [cmd]
  while c = queue.shift?
    next unless c
    return :quit if c == Gum::TUI::QUIT
    msg = c.call
    case msg
    when Gum::TUI::QuitMsg  then return :quit
    when Gum::TUI::BatchMsg then queue.concat(msg.cmds)
    when Gum::TUI::Msg      then queue << panes.update(msg)
    end
  end
  nil
end

private def layout : {Gum::TUI::Panes, Fake, Fake, Fake}
  a, b, c = Fake.new("a"), Fake.new("b"), Fake.new("c")
  panes = Gum::TUI::Panes.new(Gum::TUI.row(
    Gum::TUI.pane("a", a, Gum::TUI::Size.cells(10)),
    Gum::TUI.column(Gum::TUI.pane("b", b), Gum::TUI.pane("c", c, Gum::TUI::Size.cells(3)))))
  settle(panes, panes.update(Gum::TUI::ResizeMsg.new(40, 12)))
  {panes, a, b, c}
end

describe Gum::TUI::Panes do
  it "splits the room by cells, ratios and fills" do
    s = Gum::TUI::Size
    Gum::TUI::Panes.lengths([s.cells(10), s.fill], 40).should eq([10, 29])
    Gum::TUI::Panes.lengths([s.ratio(0.5), s.fill(1.0), s.fill(2.0)], 32).should eq([15, 5, 10])
    Gum::TUI::Panes.lengths([s.cells(50), s.fill], 20).should eq([19, 0])
    Gum::TUI::Panes.lengths([s.cells(3), s.cells(3)], 20).should eq([3, 16])
  end

  it "sizes each pane and draws them with dividers" do
    panes, a, b, c = layout
    a.view.lines.first.should eq("a 10x12")
    b.view.lines.first.should eq("b 29x8")
    c.view.lines.first.should eq("c 29x3")
    lines = Gum::Ansi.strip(panes.view).lines
    lines.size.should eq(12)
    lines.all? { |l| Gum::Ansi.width(l) == 40 }.should be_true
    lines[0].should eq("a 10x12   │b 29x8" + " " * 23)
    lines[8].should eq("a         │" + "─" * 29)
    lines[9].should start_with("a         │c 29x3")
  end

  it "sends keys to the focused pane and moves focus with the prefix" do
    panes, a, b, c = layout
    a.has_focus?.should be_true
    panes.update(key("x"))
    panes.update(prefix)
    panes.pending?.should be_true
    panes.update(key("l"))
    panes.update(key("y"))
    panes.update(prefix)
    panes.update(key("j"))
    panes.update(key("z"))
    {a.keys, b.keys, c.keys}.should eq({["x"], ["y"], ["z"]})
    {a.has_focus?, b.has_focus?, c.has_focus?}.should eq({false, false, true})
    panes.update(prefix)
    panes.update(key("h"))
    panes.focused.try(&.name).should eq("a")
    panes.update(prefix)
    panes.update(prefix)
    a.keys.last.should eq("ctrl+@")
  end

  it "routes a click to the pane under it in its own cells and keeps a drag there" do
    panes, a, b, _ = layout
    m = Gum::TUI::MouseMsg
    panes.update(m.new(Gum::TUI::MouseMsg::Button::Left, 15, 2))
    panes.focused.try(&.name).should eq("b")
    panes.update(m.new(Gum::TUI::MouseMsg::Button::Left, 3, 4, motion: true))
    panes.update(m.new(Gum::TUI::MouseMsg::Button::Left, 3, 4, release: true))
    b.mice.map { |e| {e.x, e.y, e.motion?, e.release?} }.should eq([{4, 2, false, false}, {-8, 4, true, false}, {-8, 4, false, true}])
    a.mice.should be_empty
    panes.update(m.new(Gum::TUI::MouseMsg::Button::WheelDown, 2, 2))
    a.mice.size.should eq(1)
    panes.focused.try(&.name).should eq("b")
  end

  it "sends a command's answer to the pane that asked" do
    panes, a, b, _ = layout
    b.reply = -> { Answer.new.as(Gum::TUI::Msg?) }
    panes.update(prefix)
    panes.update(key("l"))
    cmd = panes.update(key("y"))
    b.reply = nil
    settle(panes, cmd)
    b.msgs.count(&.is_a?(Answer)).should eq(1)
    a.msgs.count(&.is_a?(Answer)).should eq(0)
  end

  it "closes a pane whose model quits and quits when none is left" do
    panes, a, b, c = layout
    a.reply = Gum::TUI::QUIT
    settle(panes, panes.update(key("q"))).should be_nil
    panes.leaves.map(&.name).should eq(%w(b c))
    b.view.lines.first.should eq("b 40x8")
    panes.focused.try(&.name).should eq("b")
    b.reply = Gum::TUI::QUIT
    settle(panes, panes.update(key("q")))
    c.reply = Gum::TUI::QUIT
    settle(panes, panes.update(key("q"))).should eq(:quit)
  end

  it "lets the owner decide what a quitting pane does" do
    panes, a, _, _ = layout
    quits = [] of {String, Bool}
    panes.on_quit { |leaf, interrupted| quits << {leaf.name, interrupted}; nil }
    a.reply = Gum::TUI::INTERRUPT
    settle(panes, panes.update(key("q")))
    quits.should eq([{"a", true}])
    panes.leaves.size.should eq(3)
  end

  it "zooms the focused pane and back" do
    panes, a, _, _ = layout
    panes.update(prefix)
    panes.update(key("z"))
    a.view.lines.first.should eq("a 40x12")
    Gum::Ansi.strip(panes.view).lines.first.should eq("a 40x12" + " " * 33)
    panes.update(prefix)
    panes.update(key("z"))
    a.view.lines.first.should eq("a 10x12")
  end

  it "shows one tab of a stack and flips between them" do
    a, b = Fake.new("a"), Fake.new("b")
    panes = Gum::TUI::Panes.new(Gum::TUI.stack(Gum::TUI.pane("a", a), Gum::TUI.pane("b", b)))
    panes.update(Gum::TUI::ResizeMsg.new(20, 5))
    lines = Gum::Ansi.strip(panes.view).lines
    lines[0].should eq(" a  b " + " " * 14)
    lines[1].should start_with("a 20x4")
    panes.update(prefix)
    panes.update(key("n"))
    panes.focused.try(&.name).should eq("b")
    Gum::Ansi.strip(panes.view).lines[1].should start_with("b 20x4")
    m = Gum::TUI::MouseMsg
    panes.update(m.new(Gum::TUI::MouseMsg::Button::Left, 1, 0))
    panes.focused.try(&.name).should eq("a")
  end

  it "adds a pane beside another" do
    panes, a, _, _ = layout
    d = Fake.new("d")
    settle(panes, panes.add(Gum::TUI.pane("d", d), panes["a"], Gum::TUI::Axis::Column))
    a.view.lines.first.should eq("a 10x5")
    d.view.lines.first.should eq("d 10x6")
  end

  it "addresses the answer to a handed-over terminal" do
    panes, a, _, _ = layout
    a.reply = -> { Gum::TUI::ExecMsg.new(["true"]) { |_| Answer.new.as(Gum::TUI::Msg?) }.as(Gum::TUI::Msg?) }
    cmd = panes.update(key("e"))
    a.reply = nil
    exec = cmd.not_nil!.call.as(Gum::TUI::ExecMsg)
    answer = exec.callback.call(true).as(Gum::TUI::PaneMsg)
    panes.update(answer)
    a.msgs.count(&.is_a?(Answer)).should eq(1)
  end
end

describe "Gum::TUI::Panes frames" do
  it "boxes a column with a heading, a caption and a joined rule" do
    a, b = Fake.new("a"), Fake.new("b")
    split = Gum::TUI.column(Gum::TUI.pane("a", a), Gum::TUI.pane("b", b, Gum::TUI::Size.cells(1)),
      frame: Gum::Border::ROUNDED, heading: "box")
    split.frame_style = Gum::Style.new
    split.caption = "hint"
    panes = Gum::TUI::Panes.new(split)
    panes.update(Gum::TUI::ResizeMsg.new(12, 6))
    Gum::Ansi.strip(panes.view).split('\n').should eq [
      "╭─ box ────╮",
      "│a 10x2    │",
      "│a         │",
      "├──────────┤",
      "│b 10x1    │",
      "╰─ hint ───╯",
    ]
  end

  it "joins a row's dividers to the edges and offsets the mouse" do
    a, b = Fake.new("a"), Fake.new("b")
    split = Gum::TUI.row(Gum::TUI.pane("a", a, Gum::TUI::Size.cells(4)), Gum::TUI.pane("b", b), frame: Gum::Border::NORMAL)
    split.frame_style = Gum::Style.new
    panes = Gum::TUI::Panes.new(split)
    panes.update(Gum::TUI::ResizeMsg.new(10, 3))
    Gum::Ansi.strip(panes.view).split('\n').should eq ["┌────┬───┐", "│a 4x│b 3│", "└────┴───┘"]
    panes.update(Gum::TUI::MouseMsg.new(Gum::TUI::MouseMsg::Button::Left, 6, 1))
    b.mice.last.x.should eq 0
    b.mice.last.y.should eq 0
  end
end

describe "Gum::TUI::Panes#cover" do
  it "shows a pane in place of another until it closes" do
    a, b, c = Fake.new("a"), Fake.new("b"), Fake.new("c")
    panes = Gum::TUI::Panes.new(Gum::TUI.column(Gum::TUI.pane("a", a), Gum::TUI.pane("b", b, Gum::TUI::Size.cells(1))))
    panes.update(Gum::TUI::ResizeMsg.new(6, 4))
    cover = Gum::TUI.pane("c", c)
    panes.cover(cover, panes["a"])
    panes.focused.should eq cover
    Gum::Ansi.strip(panes.view).split('\n').should eq ["c 6x2 ", "c     ", "──────", "b 6x1 "]
    panes.close(cover)
    panes.focused.try(&.name).should eq "a"
    Gum::Ansi.strip(panes.view).split('\n')[0].should eq "a 6x2 "
  end
end
