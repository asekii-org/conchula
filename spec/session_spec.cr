require "./spec_helper"

private alias Session = Gum::Commands::Session

private def leaf_names(node : Gum::TUI::Node) : Array(String)
  names = [] of String
  node.each_leaf { |l| names << l.name }
  names
end

private def server(layout = "row(log, menu:10)") : {Session::Server, UNIXServer, String}
  path = File.join(Dir.tempdir, "gum-spec-#{Process.pid}-#{Random.rand(1_000_000)}.sock")
  listener = UNIXServer.new(path)
  pty = Gum::Term::Pty.new(80, 24)
  model = Session::Server.new(Session::Layout.parse(layout), listener, pty, "/dev/null")
  model.update(Gum::TUI::ResizeMsg.new(40, 6))
  {model, listener, path}
end

private def connect(model : Session::Server, hello : String) : {Session::Client, UNIXSocket}
  ours, theirs = UNIXSocket.pair
  client = Session::Client.new(ours)
  model.update(Session::LineMsg.new(client, hello))
  {client, theirs}
end

describe Session::Layout do
  it "reads nested splits with sizes" do
    node = Session::Layout.parse("row(log, column(menu:10, preview):40%)")
    leaf_names(node).should eq(%w(log menu preview))
    split = node.as(Gum::TUI::Split)
    split.axis.should eq(Gum::TUI::Axis::Row)
    split.children[1].size.should eq(Gum::TUI::Size.ratio(0.4))
    split.children[1].as(Gum::TUI::Split).children[0].size.should eq(Gum::TUI::Size.cells(10))
  end

  it "reads a stack and weighted shares" do
    node = Session::Layout.parse("stack(a, b:2fr)")
    node.should be_a(Gum::TUI::Stack)
    node.as(Gum::TUI::Stack).children[1].size.should eq(Gum::TUI::Size.fill(2.0))
  end

  it "defaults to a log pane" do
    leaf_names(Session::Layout.parse("")).should eq(%w(log))
  end

  it "rejects bad text and repeated panes" do
    expect_raises(Gum::Error, /expected/) { Session::Layout.parse("row(a,") }
    expect_raises(Gum::Error, /unexpected/) { Session::Layout.parse("a b") }
    expect_raises(Gum::Error, /twice/) { Session::Layout.parse("row(a, a)") }
  end
end

describe Gum::TUI::Wire do
  it "carries keys, paste, mouse and sizes" do
    msgs = [
      Gum::TUI::KeyMsg.new(Gum::TUI::Key.new("a", "a", alt: true)),
      Gum::TUI::PasteMsg.new("x\ny"),
      Gum::TUI::MouseMsg.new(Gum::TUI::MouseMsg::Button::Left, 3, 4, motion: true),
      Gum::TUI::ResizeMsg.new(30, 7),
    ] of Gum::TUI::Msg
    msgs.each do |msg|
      back = Gum::TUI::Wire.decode(Gum::TUI::Wire.encode(msg).not_nil!)
      Gum::TUI::Wire.encode(back.not_nil!).should eq(Gum::TUI::Wire.encode(msg))
    end
  end

  it "skips lines that hold no event" do
    Gum::TUI::Wire.decode("nope").should be_nil
    Gum::TUI::Wire.decode(%({"t":"frame","view":""})).should be_nil
  end
end

describe Session::Server do
  it "gives a named pane to a client, sends its size and shows its frames" do
    model, listener, path = server
    client, theirs = connect(model, %({"t":"hello","pane":"menu"}))
    size = Gum::TUI::Wire.decode(theirs.gets.not_nil!).as(Gum::TUI::ResizeMsg)
    size.width.should eq(10)
    size.height.should eq(6)
    model.update(Session::LineMsg.new(client, %({"t":"frame","view":"MENU"})))
    model.view.lines.first.should end_with("MENU      ")
    model.update(Gum::TUI::KeyMsg.new(Gum::TUI::Key.new("j", "j")))
    Gum::TUI::Wire.decode(theirs.gets.not_nil!).as(Gum::TUI::KeyMsg).key.to_s.should eq("j")
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "adds a pane for an unknown name and removes it when the client leaves" do
    model, listener, path = server("log")
    client, theirs = connect(model, %({"t":"hello","pane":"extra"}))
    model.panes["extra"]?.should_not be_nil
    model.update(Session::LineMsg.new(client, %({"t":"bye"})))
    model.panes["extra"]?.should be_nil
    model.panes.focused.try(&.name).should eq("log")
    theirs.close
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "queues a second client of a pane until the first leaves" do
    model, listener, path = server
    first, a = connect(model, %({"t":"hello","pane":"menu"}))
    second, b = connect(model, %({"t":"hello","pane":"menu"}))
    a.gets.should_not be_nil
    model.update(Session::LineMsg.new(first, nil))
    Gum::TUI::Wire.decode(b.gets.not_nil!).should be_a(Gum::TUI::ResizeMsg)
    b.close
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "leaves the focus to clients that read keys" do
    model, listener, path = server
    _client, theirs = connect(model, %({"t":"hello","pane":"menu","input":false}))
    theirs.gets.should_not be_nil
    model.panes.focused.try(&.name).should eq("log")
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "answers info with the log terminal" do
    model, listener, path = server
    _client, theirs = connect(model, %({"t":"info"}))
    JSON.parse(theirs.gets.not_nil!)["log"].as_s.should eq("/dev/null")
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end
end
