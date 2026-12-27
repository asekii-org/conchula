require "./spec_helper"

private class Fake < Conchula::TUI::Model
  getter name : String
  getter msgs = [] of Conchula::TUI::Msg
  getter? has_focus = false
  property reply : Conchula::TUI::Cmd? = nil
  property text_cursor : Conchula::TUI::TextCursor? = nil
  @width = 0
  @height = 0

  def initialize(@name : String)
  end

  def update(msg : Conchula::TUI::Msg) : Conchula::TUI::Cmd?
    @msgs << msg
    if msg.is_a?(Conchula::TUI::ResizeMsg)
      @width = msg.width
      @height = msg.height
    end
    reply
  end

  def view : String
    Array.new(@height) { |i| i == 0 ? "#{@name} #{@width}x#{@height}" : @name }.join('\n')
  end

  def pointer_shape(x : Int32, y : Int32) : VTUtil::PointerShape
    y == 1 ? VTUtil::PointerShape::Text : VTUtil::PointerShape::Default
  end

  def focused=(value : Bool) : Nil
    @has_focus = value
  end

  def keys : Array(String)
    msgs.compact_map { |m| m.as?(Conchula::TUI::KeyMsg).try(&.to_s) }
  end

  def drags : Array(Conchula::TUI::DragMsg)
    msgs.compact_map(&.as?(Conchula::TUI::DragMsg))
  end

  def mice : Array(Conchula::TUI::MouseMsg)
    msgs.compact_map(&.as?(Conchula::TUI::MouseMsg))
  end
end

private class Answer < Conchula::TUI::Msg
end

private def key(name : String, ctrl = false) : Conchula::TUI::KeyMsg
  Conchula::TUI::KeyMsg.new(Conchula::TUI::Key.new(name, ctrl: ctrl))
end

private def desktop(kind : Conchula::TUI::DragMsg::Kind, x = -1, y = -1) : Conchula::TUI::DragMsg
  Conchula::TUI::DragMsg.new(kind, x, y, ["text/plain"])
end

# Counts the requests to the terminal that *cmd* leads to.
private def requests(panes : Conchula::TUI::Panes, cmd : Conchula::TUI::Cmd?) : Int32
  count = 0
  queue = [cmd]
  while c = queue.shift?
    case msg = c.call
    when Conchula::TUI::DragDrop::Request then count += 1
    when Conchula::TUI::BatchMsg          then queue.concat(msg.cmds)
    when Conchula::TUI::Msg               then queue << panes.update(msg)
    end
  end
  count
end

private def prefix : Conchula::TUI::KeyMsg
  key("space", ctrl: true)
end

# Runs *cmd* and feeds what it answers back, as `Program` would, without its fibers.
private def settle(panes : Conchula::TUI::Panes, cmd : Conchula::TUI::Cmd?) : Symbol?
  queue = [cmd]
  while c = queue.shift?
    next unless c
    return :quit if c == Conchula::TUI::QUIT
    msg = c.call
    case msg
    when Conchula::TUI::QuitMsg  then return :quit
    when Conchula::TUI::BatchMsg then queue.concat(msg.cmds)
    when Conchula::TUI::Msg      then queue << panes.update(msg)
    end
  end
  nil
end

private def layout : {Conchula::TUI::Panes, Fake, Fake, Fake}
  a, b, c = Fake.new("a"), Fake.new("b"), Fake.new("c")
  panes = Conchula::TUI::Panes.new(Conchula::TUI.row(
    Conchula::TUI.pane("a", a, Conchula::TUI::Size.cells(10)),
    Conchula::TUI.column(Conchula::TUI.pane("b", b), Conchula::TUI.pane("c", c, Conchula::TUI::Size.cells(3)))))
  settle(panes, panes.update(Conchula::TUI::ResizeMsg.new(40, 12)))
  {panes, a, b, c}
end

describe Conchula::TUI::Panes do
  it "splits the room by cells, ratios and fills" do
    s = Conchula::TUI::Size
    Conchula::TUI::Panes.lengths([s.cells(10), s.fill], 40).should eq([10, 29])
    Conchula::TUI::Panes.lengths([s.ratio(0.5), s.fill(1.0), s.fill(2.0)], 32).should eq([15, 5, 10])
    Conchula::TUI::Panes.lengths([s.cells(50), s.fill], 20).should eq([19, 0])
    Conchula::TUI::Panes.lengths([s.cells(3), s.cells(3)], 20).should eq([3, 16])
  end

  it "keeps sizes between their minimum and maximum" do
    s = Conchula::TUI::Size
    lengths = ->(sizes : Array(Conchula::TUI::Size), total : Int32) { Conchula::TUI::Panes.lengths(sizes, total) }
    lengths.call([s.ratio(0.5, max: 10), s.fill], 41).should eq([10, 30])
    lengths.call([s.ratio(0.1, min: 20), s.fill], 41).should eq([20, 20])
    lengths.call([s.fill(max: 5), s.fill, s.fill], 32).should eq([5, 12, 13])
    lengths.call([s.fill(min: 20), s.fill, s.fill], 32).should eq([20, 5, 5])
    lengths.call([s.fill(min: 20, max: 10), s.fill], 41).should eq([20, 20])
    # A minimum later in the order is kept out of the reach of what comes before it.
    lengths.call([s.cells(50), s.fill(min: 5)], 20).should eq([14, 5])
  end

  it "gives the earlier minimums their room first when they don't all fit" do
    s = Conchula::TUI::Size
    Conchula::TUI::Panes.lengths([s.fill(min: 10), s.fill(min: 10)], 16).should eq([10, 5])
    Conchula::TUI::Panes.lengths([s.fill(min: 10), s.cells(4, min: 4)], 6).should eq([5, 0])
  end

  it "gives what the maximums leave over to the last size that can grow" do
    s = Conchula::TUI::Size
    Conchula::TUI::Panes.lengths([s.cells(5), s.fill(max: 10)], 41).should eq([30, 10])
    Conchula::TUI::Panes.lengths([s.fill(max: 5), s.fill(max: 5)], 41).should eq([5, 5])
  end

  it "takes the gap off the room" do
    s = Conchula::TUI::Size
    Conchula::TUI::Panes.lengths([s.fill, s.fill], 20, 0).should eq([10, 10])
    Conchula::TUI::Panes.lengths([s.fill, s.fill], 20, 4).should eq([8, 8])
    Conchula::TUI::Panes.lengths([] of Conchula::TUI::Size, 20).should be_empty
  end

  it "sizes each pane and draws them with dividers" do
    panes, a, b, c = layout
    a.view.lines.first.should eq("a 10x12")
    b.view.lines.first.should eq("b 29x8")
    c.view.lines.first.should eq("c 29x3")
    lines = Conchula::Ansi.strip(panes.view).lines
    lines.size.should eq(12)
    lines.all? { |l| Conchula::Ansi.width(l) == 40 }.should be_true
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
    a.keys.last.should eq("ctrl+space")
  end

  it "routes a click to the pane under it in its own cells and keeps a drag there" do
    panes, a, b, _ = layout
    m = Conchula::TUI::MouseMsg
    panes.update(m.new(Conchula::TUI::MouseMsg::Button::Left, 15, 2))
    panes.focused.try(&.name).should eq("b")
    panes.update(m.new(Conchula::TUI::MouseMsg::Button::Left, 3, 4, motion: true))
    panes.update(m.new(Conchula::TUI::MouseMsg::Button::Left, 3, 4, release: true))
    b.mice.map { |e| {e.x, e.y, e.motion?, e.release?} }.should eq([{4, 2, false, false}, {-8, 4, true, false}, {-8, 4, false, true}])
    a.mice.should be_empty
    panes.update(m.new(Conchula::TUI::MouseMsg::Button::WheelDown, 2, 2))
    a.mice.size.should eq(1)
    panes.focused.try(&.name).should eq("b")
  end

  it "sends a command's answer to the pane that asked" do
    panes, a, b, _ = layout
    b.reply = -> { Answer.new.as(Conchula::TUI::Msg?) }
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
    a.reply = Conchula::TUI::QUIT
    settle(panes, panes.update(key("q"))).should be_nil
    panes.leaves.map(&.name).should eq(%w(b c))
    b.view.lines.first.should eq("b 40x8")
    panes.focused.try(&.name).should eq("b")
    b.reply = Conchula::TUI::QUIT
    settle(panes, panes.update(key("q")))
    c.reply = Conchula::TUI::QUIT
    settle(panes, panes.update(key("q"))).should eq(:quit)
  end

  it "lets the owner decide what a quitting pane does" do
    panes, a, _, _ = layout
    quits = [] of {String, Bool}
    panes.on_quit { |leaf, interrupted| quits << {leaf.name, interrupted}; nil }
    a.reply = Conchula::TUI::INTERRUPT
    settle(panes, panes.update(key("q")))
    quits.should eq([{"a", true}])
    panes.leaves.size.should eq(3)
  end

  it "zooms the focused pane and back" do
    panes, a, _, _ = layout
    panes.update(prefix)
    panes.update(key("z"))
    a.view.lines.first.should eq("a 40x12")
    Conchula::Ansi.strip(panes.view).lines.first.should eq("a 40x12" + " " * 33)
    panes.update(prefix)
    panes.update(key("z"))
    a.view.lines.first.should eq("a 10x12")
  end

  it "shows one tab of a stack and flips between them" do
    a, b = Fake.new("a"), Fake.new("b")
    panes = Conchula::TUI::Panes.new(Conchula::TUI.stack(Conchula::TUI.pane("a", a), Conchula::TUI.pane("b", b)))
    panes.update(Conchula::TUI::ResizeMsg.new(20, 5))
    lines = Conchula::Ansi.strip(panes.view).lines
    lines[0].should eq("ab" + " " * 14)
    lines[1].should start_with("a 20x4")
    panes.update(prefix)
    panes.update(key("n"))
    panes.focused.try(&.name).should eq("b")
    Conchula::Ansi.strip(panes.view).lines[1].should start_with("b 20x4")
    m = Conchula::TUI::MouseMsg
    panes.update(m.new(Conchula::TUI::MouseMsg::Button::Left, 1, 0))
    panes.focused.try(&.name).should eq("a")
  end

  it "folds the focused pane to its title and gives its room away" do
    panes = layout.first
    b, c = panes["b"], panes["c"]
    settle(panes, panes.focus(b))
    seen = b.model.as(Fake).msgs.size
    panes.update(prefix)
    settle(panes, panes.update(key("f")))
    b.folded?.should be_true
    panes.focused.should eq c
    lines = Conchula::Ansi.strip(panes.view).lines
    lines[0].should contain "▸ b"
    lines[2].should contain "c 29x10"
    b.model.as(Fake).msgs.skip(seen).any?(Conchula::TUI::ResizeMsg).should be_false
    panes.update(prefix)
    settle(panes, panes.update(key("F")))
    b.folded?.should be_false
    Conchula::Ansi.strip(panes.view).lines[0].should contain "b 29x8"
  end

  it "unfolds a pane when its title is clicked or it gets the focus" do
    panes = layout.first
    b, c = panes["b"], panes["c"]
    settle(panes, panes.fold(b))
    settle(panes, panes.update(Conchula::TUI::MouseMsg.new(Conchula::TUI::MouseMsg::Button::Left, 15, 0)))
    b.folded?.should be_false
    panes.focused.should eq b
    settle(panes, panes.fold(c))
    settle(panes, panes.focus(c))
    c.folded?.should be_false
    panes.focused.should eq c
  end

  it "keeps the last open pane of a column, panes outside columns and unfoldable ones open" do
    panes = layout.first
    a, b, c = panes["a"], panes["b"], panes["c"]
    panes.fold(a).should be_nil
    settle(panes, panes.fold(b))
    panes.fold(c).should be_nil
    c.folded?.should be_false
    settle(panes, panes.unfold_all)
    panes.unfold_all.should be_nil
    c.foldable = false
    panes.fold(c).should be_nil
    settle(panes, panes.focus(b))
    panes.update(prefix)
    settle(panes, panes.update(key("z")))
    panes.fold(b).should be_nil
  end

  it "folds a row or box in a column as a whole under its title" do
    a, b, c = {"a", "b", "c"}.map { |n| Conchula::TUI.pane(n, Fake.new(n)) }
    row = Conchula::TUI.row(a, b)
    row.heading = "pair"
    panes = Conchula::TUI::Panes.new(Conchula::TUI.column(row, c))
    settle(panes, panes.update(Conchula::TUI::ResizeMsg.new(20, 8)))
    settle(panes, panes.fold(b))
    row.folded?.should be_true
    panes.focused.should eq c
    lines = Conchula::Ansi.strip(panes.view).lines
    lines[0].should contain "▸ pair"
    lines[2].should contain "c 20x6"
  end

  it "reopens a folded pane when the open one beside it closes" do
    panes = layout.first
    b, c = panes["b"], panes["c"]
    settle(panes, panes.fold(b))
    settle(panes, panes.close(c))
    b.folded?.should be_false
    panes.focused.try(&.folded?).should be_false
  end

  it "shows the titles of a stack on rows around the open pane" do
    a, b, c = Fake.new("a"), Fake.new("b"), Fake.new("c")
    stack = Conchula::TUI.stack(Conchula::TUI.pane("a", a), Conchula::TUI.pane("b", b), Conchula::TUI.pane("c", c),
      titles: Conchula::TUI::Stack::Titles::Rows)
    panes = Conchula::TUI::Panes.new(stack)
    settle(panes, panes.update(Conchula::TUI::ResizeMsg.new(10, 6)))
    lines = -> { Conchula::Ansi.strip(panes.view).lines.map(&.rstrip) }
    lines.call.should eq(["▾ a", "a 10x3", "a", "a", "▸ b", "▸ c"])
    panes.update(prefix)
    settle(panes, panes.update(key("n")))
    panes.focused.should eq(panes["b"])
    lines.call.should eq(["▸ a", "▾ b", "b 10x3", "b", "b", "▸ c"])
    settle(panes, panes.update(Conchula::TUI::MouseMsg.new(Conchula::TUI::MouseMsg::Button::Left, 2, 5)))
    panes.focused.should eq(panes["c"])
    settle(panes, panes.update(Conchula::TUI::MouseMsg.new(Conchula::TUI::MouseMsg::Button::Left, 2, 0)))
    panes.focused.should eq(panes["a"])
    settle(panes, panes.update(Conchula::TUI::ResizeMsg.new(10, 3)))
    lines.call.first.should eq("abc")
  end

  it "fills its rectangle with folded and stacked panes however small it is" do
    (1..9).each do |width|
      (1..9).each do |height|
        rows = Conchula::TUI.stack(Conchula::TUI.pane("a", Fake.new("a")), Conchula::TUI.pane("b", Fake.new("b")),
          Conchula::TUI.pane("c", Fake.new("c")), titles: Conchula::TUI::Stack::Titles::Rows)
        panes = Conchula::TUI::Panes.new(Conchula::TUI.column(rows, Conchula::TUI.pane("d", Fake.new("d"))))
        settle(panes, panes.update(Conchula::TUI::ResizeMsg.new(width, height)))
        2.times do |i|
          settle(panes, panes.fold(panes["d"])) if i == 1
          lines = panes.view.lines
          lines.size.should eq(height)
          lines.each { |l| Conchula::Ansi.width(l).should eq(width) }
        end
      end
    end
  end

  it "adds a pane beside another" do
    panes, a, _, _ = layout
    d = Fake.new("d")
    settle(panes, panes.add(Conchula::TUI.pane("d", d), panes["a"], Conchula::TUI::Axis::Column))
    a.view.lines.first.should eq("a 10x5")
    d.view.lines.first.should eq("d 10x6")
  end

  it "addresses the answer to a handed-over terminal" do
    panes, a, _, _ = layout
    a.reply = -> { Conchula::TUI::ExecMsg.new(["true"]) { |_| Answer.new.as(Conchula::TUI::Msg?) }.as(Conchula::TUI::Msg?) }
    cmd = panes.update(key("e"))
    a.reply = nil
    exec = cmd.not_nil!.call.as(Conchula::TUI::ExecMsg)
    answer = exec.callback.call(true).as(Conchula::TUI::PaneMsg)
    panes.update(answer)
    a.msgs.count(&.is_a?(Answer)).should eq(1)
  end
end

describe "Conchula::TUI::Panes frames" do
  it "boxes a column with a heading, a caption and a joined rule" do
    a, b = Fake.new("a"), Fake.new("b")
    split = Conchula::TUI.column(Conchula::TUI.pane("a", a), Conchula::TUI.pane("b", b, Conchula::TUI::Size.cells(1)),
      frame: Conchula::Border::ROUNDED, heading: "box")
    split.frame_style = Conchula::Style.new
    split.caption = "hint"
    panes = Conchula::TUI::Panes.new(split)
    panes.update(Conchula::TUI::ResizeMsg.new(12, 6))
    Conchula::Ansi.strip(panes.view).split('\n').should eq [
      "╭──box───╮",
      "│a 10x2    │",
      "│a         │",
      "├──────────┤",
      "│b 10x1    │",
      "╰─ hint ───╯",
    ]
  end

  it "cuts a heading inside its round ends and leaves a styled one as it is" do
    top = ->(heading : String, width : Int32) do
      drawn(Conchula::TUI.box(Conchula::TUI.pane("a", Fake.new("a")), heading: heading), width, 3).first
    end
    top.call("a long title", 12).should eq "╭──a l…──╮"
    top.call("\e[1mt\e[0m", 12).should eq "╭─ t ──────╮"
    (2..12).each { |width| Conchula::Ansi.width(top.call("title", width)).should eq width }
  end

  it "joins a divider right after a title and fits text up to the last cell of an edge" do
    row = Conchula::TUI.row(Conchula::TUI.pane("a", Fake.new("a"), Conchula::TUI::Size.cells(5)),
      Conchula::TUI.pane("b", Fake.new("b")), frame: Conchula::Border::NORMAL, heading: "t")
    drawn(row, 12, 3).first.should eq "┌──\u{e0b6}t\u{e0b4}┬────┐"
    row.caption = "hint"
    drawn(row, 6, 3).last.should eq "└─ h┴┘"
    drawn(row, 9, 3).last.should eq "└─ hint─┘"
    drawn(row, 10, 3).last.should eq "└─ hint ─┘"
  end

  it "joins a row's dividers to the edges and offsets the mouse" do
    a, b = Fake.new("a"), Fake.new("b")
    split = Conchula::TUI.row(Conchula::TUI.pane("a", a, Conchula::TUI::Size.cells(4)), Conchula::TUI.pane("b", b), frame: Conchula::Border::NORMAL)
    split.frame_style = Conchula::Style.new
    panes = Conchula::TUI::Panes.new(split)
    panes.update(Conchula::TUI::ResizeMsg.new(10, 3))
    Conchula::Ansi.strip(panes.view).split('\n').should eq ["┌────┬───┐", "│a 4x│b 3│", "└────┴───┘"]
    panes.update(Conchula::TUI::MouseMsg.new(Conchula::TUI::MouseMsg::Button::Left, 6, 1))
    b.mice.last.x.should eq 0
    b.mice.last.y.should eq 0
  end
end

private def drawn(split : Conchula::TUI::Split, width : Int32, height : Int32) : Array(String)
  split.frame_style = Conchula::Style.new
  panes = Conchula::TUI::Panes.new(split)
  panes.update(Conchula::TUI::ResizeMsg.new(width, height))
  Conchula::Ansi.strip(panes.view).split('\n')
end

describe "Conchula::TUI::Panes gaps and padding" do
  it "boxes one pane with padding" do
    box = Conchula::TUI.box(Conchula::TUI.pane("a", Fake.new("a")), heading: "t", padding: {1, 2, 0, 1})
    drawn(box, 12, 5).should eq [
      "╭──t─────╮",
      "│          │",
      "│ a 7x2    │",
      "│ a        │",
      "╰──────────╯",
    ]
  end

  it "puts blank cells in place of the dividers" do
    pane = ->(name : String) { Conchula::TUI.pane(name, Fake.new(name)) }
    drawn(Conchula::TUI.row(pane.call("a"), pane.call("b"), gap: 2), 12, 1).should eq ["a 5x1  b 5x1"]
    drawn(Conchula::TUI.row(pane.call("a"), pane.call("b"), gap: 0), 12, 1).should eq ["a 6x1 b 6x1 "]
    drawn(Conchula::TUI.column(pane.call("a"), pane.call("b"), gap: 1), 5, 3).should eq ["a 5x1", "     ", "b 5x1"]
    drawn(Conchula::TUI.row(pane.call("a"), pane.call("b"), gap: 1, frame: Conchula::Border::NORMAL), 13, 3).should eq [
      "┌───────────┐", "│a 5x1 b 5x1│", "└───────────┘",
    ]
  end

  it "runs the dividers through the padding" do
    pane = ->(name : String) { Conchula::TUI.pane(name, Fake.new(name)) }
    drawn(Conchula::TUI.row(pane.call("a"), pane.call("b"), padding: {1, 1, 0, 1}, frame: Conchula::Border::NORMAL), 15, 4).should eq [
      "┌──────┬──────┐", "│      │      │", "│ a 5x1│b 5x1 │", "└──────┴──────┘",
    ]
    drawn(Conchula::TUI.column(pane.call("a"), pane.call("b"), padding: {0, 1, 0, 1}, frame: Conchula::Border::NORMAL), 9, 5).should eq [
      "┌───────┐", "│ a 5x1 │", "├───────┤", "│ b 5x1 │", "└───────┘",
    ]
  end

  it "leaves the room no pane may take blank" do
    size = Conchula::TUI::Size.fill(max: 5)
    drawn(Conchula::TUI.row(Conchula::TUI.pane("a", Fake.new("a"), size)), 8, 1).should eq ["a 5x1   "]
    drawn(Conchula::TUI.column(Conchula::TUI.pane("a", Fake.new("a"), Conchula::TUI::Size.fill(max: 1))), 5, 2).should eq ["a 5x1", "     "]
  end

  it "fills its rectangle exactly however small it is" do
    {Conchula::TUI::Axis::Row, Conchula::TUI::Axis::Column}.each do |axis|
      {nil, 0, 3}.each do |gap|
        {Conchula::Border::NONE, Conchula::Border::ROUNDED}.each do |frame|
          (1..9).each do |width|
            (1..9).each do |height|
              nodes = Array(Conchula::TUI::Node).new(3) { |i| Conchula::TUI.pane("p#{i}", Fake.new("p#{i}")) }
              lines = drawn(Conchula::TUI::Split.new(axis, nodes, frame: frame, gap: gap, padding: {1, 2, 1, 2}), width, height)
              lines.size.should eq height
              lines.each { |l| Conchula::Ansi.width(l).should eq width }
            end
          end
        end
      end
    end
  end

  it "sends the mouse past the padding" do
    a = Fake.new("a")
    panes = Conchula::TUI::Panes.new(Conchula::TUI.box(Conchula::TUI.pane("a", a), padding: {1, 1, 1, 1}))
    panes.update(Conchula::TUI::ResizeMsg.new(10, 6))
    panes.update(Conchula::TUI::MouseMsg.new(Conchula::TUI::MouseMsg::Button::Left, 2, 2))
    a.mice.last.x.should eq 0
    a.mice.last.y.should eq 0
  end
end

describe "Conchula::TUI::Panes#cover" do
  it "shows a pane in place of another until it closes" do
    a, b, c = Fake.new("a"), Fake.new("b"), Fake.new("c")
    panes = Conchula::TUI::Panes.new(Conchula::TUI.column(Conchula::TUI.pane("a", a), Conchula::TUI.pane("b", b, Conchula::TUI::Size.cells(1))))
    panes.update(Conchula::TUI::ResizeMsg.new(6, 4))
    cover = Conchula::TUI.pane("c", c)
    panes.cover(cover, panes["a"])
    panes.focused.should eq cover
    Conchula::Ansi.strip(panes.view).split('\n').should eq ["c 6x2 ", "c     ", "──────", "b 6x1 "]
    panes.close(cover)
    panes.focused.try(&.name).should eq "a"
    Conchula::Ansi.strip(panes.view).split('\n')[0].should eq "a 6x2 "
  end
end

private def left(x : Int32, y : Int32, *, release = false, motion = false) : Conchula::TUI::MouseMsg
  Conchula::TUI::MouseMsg.new(Conchula::TUI::MouseMsg::Button::Left, x, y, release: release, motion: motion)
end

private def press(panes : Conchula::TUI::Panes, name : String) : Nil
  settle(panes, panes.update(prefix))
  settle(panes, panes.update(key(name)))
end

private def drag(panes : Conchula::TUI::Panes, from : {Int32, Int32}, to : {Int32, Int32}) : Nil
  settle(panes, panes.update(left(*from)))
  settle(panes, panes.update(left(*to, motion: true)))
  settle(panes, panes.update(left(*to, release: true)))
end

private def row(sizes : Array(Conchula::TUI::Size), width : Int32) : Conchula::TUI::Panes
  leaves = sizes.map_with_index { |size, i| Conchula::TUI.pane(i.to_s, Fake.new(i.to_s), size).as(Conchula::TUI::Node) }
  panes = Conchula::TUI::Panes.new(Conchula::TUI::Split.new(Conchula::TUI::Axis::Row, leaves))
  settle(panes, panes.update(Conchula::TUI::ResizeMsg.new(width, 5)))
  panes
end

private def widths(panes : Conchula::TUI::Panes, count : Int32) : Array(Int32)
  Array.new(count) { |i| panes[i.to_s].rect.width }
end

describe "Conchula::TUI::Panes dividers" do
  it "moves the divider beside the focused pane by key" do
    panes, a, b, c = layout
    panes.focus(panes["a"])
    press(panes, "L")
    panes["a"].rect.width.should eq 14
    a.view.lines.first.should eq "a 14x12"
    press(panes, "H")
    panes["a"].rect.width.should eq 10
    press(panes, "J")
    panes["a"].rect.width.should eq 10

    panes.focus(panes["c"])
    press(panes, "K")
    panes["c"].rect.height.should eq 5
    c.view.lines.first.should eq "c 29x5"
    press(panes, "J")
    panes["c"].rect.height.should eq 3
    # The column has no divider to the side: the row around it has.
    press(panes, "L")
    panes["a"].rect.width.should eq 14
    b.view.lines.first.should eq "b 25x8"
  end

  it "leaves dividers alone while a pane is zoomed" do
    panes, _, _, _ = layout
    panes.focus(panes["a"])
    panes.zoomed = true
    press(panes, "L")
    panes.zoomed = false
    panes["a"].rect.width.should eq 10
  end

  it "drags a divider with the left button" do
    panes, a, _, _ = layout
    drag(panes, {10, 3}, {20, 9})
    panes["a"].rect.width.should eq 20
    a.mice.should be_empty
    drag(panes, {25, 8}, {0, 5})
    panes["b"].rect.height.should eq 5
    panes["c"].rect.height.should eq 6
    # Released: the pointer moves nothing.
    settle(panes, panes.update(left(30, 3, motion: true)))
    panes["a"].rect.width.should eq 20
  end

  it "keeps a cell of both panes, and their limits" do
    panes, _, _, _ = layout
    drag(panes, {10, 3}, {0, 3})
    panes["a"].rect.width.should eq 1
    drag(panes, {1, 3}, {39, 3})
    panes["a"].rect.width.should eq 38

    size = Conchula::TUI::Size
    panes = row([size.cells(10, min: 5, max: 12), size.fill], 40)
    drag(panes, {10, 1}, {30, 1})
    widths(panes, 2).should eq [12, 27]
    drag(panes, {12, 1}, {0, 1})
    widths(panes, 2).should eq [5, 34]
  end

  it "follows the pointer exactly between shares and weights" do
    size = Conchula::TUI::Size
    [size.ratio(0.3), size.fill].each do |kind|
      panes = row([kind, kind, size.fill], 62)
      total = widths(panes, 2).sum
      at = panes["0"].rect.width
      last = panes["2"].rect.width
      (1...total).each do |length|
        drag(panes, {at, 1}, {length, 1})
        widths(panes, 3).should eq [length, total - length, last]
        at = length
      end
    end
  end

  it "keeps the share of a folded pane" do
    panes = Conchula::TUI::Panes.new(Conchula::TUI.column(
      Conchula::TUI.pane("a", Fake.new("a")), Conchula::TUI.pane("b", Fake.new("b")), Conchula::TUI.pane("c", Fake.new("c"))))
    settle(panes, panes.update(Conchula::TUI::ResizeMsg.new(20, 32)))
    panes.fold(panes["b"])
    panes.focus(panes["a"])
    press(panes, "J")
    settle(panes, panes.unfold_all)
    panes["b"].rect.height.should eq 10
    panes["a"].rect.height.should be > panes["c"].rect.height
  end

  it "keeps dividers fixed that are not resizable" do
    split = Conchula::TUI.row(Conchula::TUI.pane("a", Fake.new("a"), Conchula::TUI::Size.cells(10)), Conchula::TUI.pane("b", Fake.new("b")))
    split.resizable = false
    panes = Conchula::TUI::Panes.new(split)
    settle(panes, panes.update(Conchula::TUI::ResizeMsg.new(40, 12)))
    drag(panes, {10, 3}, {20, 3})
    press(panes, "L")
    panes["a"].rect.width.should eq 10
  end

  it "asks the pane under the pointer for its shape, and shows a resize shape on dividers" do
    panes, _, b, _ = layout
    panes.pointer_shape(2, 1).should eq VTUtil::PointerShape::Text
    panes.pointer_shape(2, 4).should eq VTUtil::PointerShape::Default
    rect = panes["b"].rect
    panes.pointer_shape(rect.x + 1, rect.y + 1).should eq VTUtil::PointerShape::Text
    across = panes.pointer_shape(10, 5)
    across.css.should match(/resize/)
    panes.update(left(10, 5))
    panes.pointer_shape(2, 1).should eq across
    panes.update(left(10, 5, release: true))
    panes.pointer_shape(2, 1).should eq VTUtil::PointerShape::Text
  end

  it "places the focused pane's text cursor and hides it under the hint line" do
    panes, a, b, _ = layout
    b.text_cursor = Conchula::TUI::TextCursor.new(1, 1)
    panes.text_cursor.should be_nil
    settle(panes, panes.focus(panes["b"]))
    rect = panes["b"].rect
    cursor = panes.text_cursor.should_not be_nil
    {cursor.x, cursor.y}.should eq({rect.x + 1, rect.y + 1})
    b.text_cursor = Conchula::TUI::TextCursor.new(rect.width, 0)
    panes.text_cursor.should be_nil

    settle(panes, panes.focus(panes["a"]))
    a.text_cursor = Conchula::TUI::TextCursor.new(0, panes["a"].rect.height - 1)
    panes.text_cursor.should_not be_nil
    settle(panes, panes.update(prefix))
    panes.text_cursor.should be_nil
  end

  it "sends desktop drags to the pane under them and tells the pane they leave" do
    panes, a, b, _ = layout
    rect = panes["b"].rect
    requests(panes, panes.update(desktop(:moved, 2, 1))).should eq 0
    {a.drags.last.x, a.drags.last.y}.should eq({2, 1})
    requests(panes, panes.update(desktop(:moved, rect.x + 3, rect.y + 1))).should eq 1
    a.drags.last.left?.should be_true
    {b.drags.last.x, b.drags.last.y}.should eq({3, 1})
    b.drags.last.offers?("text/plain").should be_true
    panes.update(desktop(:left))
    b.drags.last.left?.should be_true
    a.drags.size.should eq 2
  end

  it "passes a pane's answer to a drag on to the program" do
    panes, a, _, _ = layout
    a.reply = Conchula::TUI::DragDrop.accept_cmd(["text/plain"])
    requests(panes, panes.update(desktop(:moved, 2, 1))).should eq 1
  end

  it "sends the data of a drop to the pane that got it" do
    panes, a, b, _ = layout
    settle(panes, panes.focus(panes["a"]))
    rect = panes["b"].rect
    panes.update(desktop(:dropped, rect.x, rect.y))
    panes.update(Conchula::TUI::DropDataMsg.new("text/plain", "hi".to_slice))
    b.msgs.last.should be_a(Conchula::TUI::DropDataMsg)
    a.msgs.any?(Conchula::TUI::DropDataMsg).should be_false
  end

  it "finishes a drop that no pane can take" do
    panes, _, b, _ = layout
    requests(panes, panes.update(desktop(:dropped, 10, 5))).should eq 1
    rect = panes["b"].rect
    panes.update(desktop(:dropped, rect.x, rect.y))
    requests(panes, panes.close(panes["b"])).should eq 1
    b.drags.size.should eq 1
  end

  it "tells the pane a drag out began in how it ended" do
    panes, a, b, _ = layout
    settle(panes, panes.focus(panes["a"]))
    rect = panes["b"].rect
    panes.update(Conchula::TUI::DragGestureMsg.new(rect.x + 2, rect.y))
    gesture = b.msgs.last.as(Conchula::TUI::DragGestureMsg)
    {gesture.x, gesture.y}.should eq({2, 0})
    panes.update(Conchula::TUI::DragEndMsg.new)
    b.msgs.last.should be_a(Conchula::TUI::DragEndMsg)
    a.msgs.any?(Conchula::TUI::DragEndMsg).should be_false
  end

  it "lists the keys that apply while the prefix is held" do
    panes, _, _, _ = layout
    before = panes.view
    settle(panes, panes.update(prefix))
    hint = Conchula::Ansi.strip(panes.view.split('\n').last)
    hint.should contain "go"
    panes.view.split('\n').size.should eq before.split('\n').size
    settle(panes, panes.update(key("esc")))
    panes.view.should eq before
  end

  it "lets go of the prefix on a click" do
    panes, a, _, _ = layout
    settle(panes, panes.update(prefix))
    settle(panes, panes.update(left(2, 4)))
    settle(panes, panes.update(left(2, 4, release: true)))
    settle(panes, panes.update(key("l")))
    a.keys.should contain "l"
  end

  it "lets go of the prefix on a paste" do
    panes, a, _, _ = layout
    settle(panes, panes.update(prefix))
    settle(panes, panes.update(Conchula::TUI::PasteMsg.new("text")))
    settle(panes, panes.update(key("l")))
    a.keys.should contain "l"
  end

  it "drags touching panes by either of their facing edges, without a divider line" do
    [Conchula::TUI::Axis::Row, Conchula::TUI::Axis::Column].each do |axis|
      a, b = Fake.new("a"), Fake.new("b")
      split = Conchula::TUI::Split.new(axis, [Conchula::TUI.pane("a", a).as(Conchula::TUI::Node), Conchula::TUI.pane("b", b).as(Conchula::TUI::Node)])
      split.touching = true
      panes = Conchula::TUI::Panes.new(split)
      settle(panes, panes.update(Conchula::TUI::ResizeMsg.new(40, 20)))
      Conchula::Ansi.strip(panes.view).should_not match(/[│─]/)

      row = axis.row?
      at = ->(cell : Int32) { row ? {cell, 5} : {5, cell} }
      start = -> { row ? panes["b"].rect.x : panes["b"].rect.y }
      edge = start.call
      (row ? panes["a"].rect.right : panes["a"].rect.bottom).should eq edge
      [edge - 1, edge].each { |cell| panes.pointer_shape(*at.call(cell)).css.should eq(row ? "ew-resize" : "ns-resize") }
      [edge - 2, edge + 1].each { |cell| panes.pointer_shape(*at.call(cell)).css.should_not match(/resize/) }

      drag(panes, at.call(edge - 1), at.call(edge + 2))
      start.call.should eq edge + 3
      drag(panes, at.call(edge + 3), at.call(edge))
      start.call.should eq edge
      a.mice.should be_empty
      b.mice.should be_empty
    end
  end
end
