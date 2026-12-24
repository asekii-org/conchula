require "./spec_helper"

private alias Session = Conchula::Commands::Session

private def leaf_names(node : Conchula::TUI::Node) : Array(String)
  names = [] of String
  node.each_leaf { |l| names << l.name }
  names
end

private def server(layout = "row(log, menu:10)") : {Session::Server, UNIXServer, String}
  path = File.join(Dir.tempdir, "conchula-spec-#{Process.pid}-#{Random.rand(1_000_000)}.sock")
  listener = UNIXServer.new(path)
  pty = Conchula::Term::Pty.new(80, 24)
  model = Session::Server.new(Session::Layout.parse(layout), listener, pty, "/dev/null")
  model.update(Conchula::TUI::ResizeMsg.new(40, 6))
  {model, listener, path}
end

# A model that records what it gets and quits on enter.
private class Fake < Conchula::TUI::Model
  getter keys = [] of String
  getter size : {Int32, Int32}? = nil

  def initialize(@text : String = "GUEST")
  end

  def update(msg : Conchula::TUI::Msg) : Conchula::TUI::Cmd?
    case msg
    when Conchula::TUI::ResizeMsg
      @size = {msg.width, msg.height}
    when Conchula::TUI::KeyMsg
      return Conchula::TUI::QUIT if msg.key.to_s == "enter"
      raise "boom" if msg.key.to_s == "x"
      return Conchula::TUI::Cmd.new { raise "late boom" } if msg.key.to_s == "y"
      if command = {"e" => "printf edited; exit 0", "s" => "sleep 30"}[msg.key.to_s]?
        return Conchula::TUI::Cmd.new {
          Conchula::TUI::ExecMsg.new(["sh", "-c", command]) { |ok| Done.new(ok).as(Conchula::TUI::Msg?) }.as(Conchula::TUI::Msg?)
        }
      end
      @keys << msg.key.to_s
    when Done
      @text = "EXEC #{msg.ok?}"
    end
    nil
  end

  def view : String
    @text
  end
end

private class Done < Conchula::TUI::Msg
  getter? ok : Bool

  def initialize(@ok : Bool)
  end
end

private def guest(pane : String?, model = Fake.new, input = true) : Session::Guest
  Session::Guest.new(model, Conchula::Context::PROCESS, pane, mouse: false, input: input)
end

# Runs *cmd* and feeds what it answers back to *model*, as the program loop would.
private def pump(model : Conchula::TUI::Model, cmd : Conchula::TUI::Cmd?, depth = 0) : Nil
  return if cmd.nil? || depth > 10
  case msg = cmd.call
  when Nil
  when Conchula::TUI::BatchMsg then msg.cmds.each { |c| pump(model, c, depth + 1) }
  else                              pump(model, model.update(msg), depth + 1)
  end
end

private def key(name : String) : Conchula::TUI::KeyMsg
  Conchula::TUI::KeyMsg.new(Conchula::TUI::Key.new(name, name.size == 1 ? name : ""))
end

private def outcome(guest : Session::Guest) : Session::Outcome?
  select
  when o = guest.done.receive
    o
  else
    nil
  end
end

CLIENT  = File.expand_path("../bin/conchula", __DIR__)
SERVICE = File.expand_path("../bin/conchula-service", __DIR__)

# Runs the C client with *env* against a listener at a fresh path in *variable*, and yields the accepted request and the
# client's process.
private def with_client(argv : Array(String), env : Hash(String, String), input : String = "",
                        variable : String = "CONCHULA_SESSION", &)
  path = File.join(Dir.tempdir, "conchula-spec-#{Process.pid}-#{Random.rand(1_000_000)}.sock")
  listener = UNIXServer.new(path)
  err = IO::Memory.new
  process = Process.new(CLIENT, argv, env: env.merge({variable => path}), input: IO::Memory.new(input),
    output: Process::Redirect::Pipe, error: err, chdir: Dir.tempdir)
  socket = listener.accept
  request = Session.read_request(socket)
  yield request, process, err
ensure
  listener.try &.close
  path.try { |p| File.delete?(p) }
end

describe Session::Layout do
  it "reads nested splits with sizes" do
    node = Session::Layout.parse("row(log, column(menu:10, preview):40%)")
    leaf_names(node).should eq(%w(log menu preview))
    split = node.as(Conchula::TUI::Split)
    split.axis.should eq(Conchula::TUI::Axis::Row)
    split.children[1].size.should eq(Conchula::TUI::Size.ratio(0.4))
    split.children[1].as(Conchula::TUI::Split).children[0].size.should eq(Conchula::TUI::Size.cells(10))
  end

  it "reads a stack and weighted shares" do
    node = Session::Layout.parse("stack(a, b:2fr)")
    node.should be_a(Conchula::TUI::Stack)
    node.as(Conchula::TUI::Stack).children[1].size.should eq(Conchula::TUI::Size.fill(2.0))
  end

  it "defaults to a log pane" do
    leaf_names(Session::Layout.parse("")).should eq(%w(log))
  end

  it "rejects bad text and repeated panes" do
    expect_raises(Conchula::Error, /expected/) { Session::Layout.parse("row(a,") }
    expect_raises(Conchula::Error, /unexpected/) { Session::Layout.parse("a b") }
    expect_raises(Conchula::Error, /twice/) { Session::Layout.parse("row(a, a)") }
  end
end

describe Conchula::Context do
  it "keeps each fiber's streams apart" do
    read_a, write_a = IO.pipe
    read_b, write_b = IO.pipe
    a = Conchula::Context.new(STDIN, write_a, STDERR, {"TERM" => "dumb"})
    b = Conchula::Context.new(STDIN, write_b, STDERR, {"TERM" => "dumb", "X" => "1"}, "/tmp")
    done = Channel(Nil).new
    spawn { Conchula.with_context(a) { Fiber.yield; Conchula.puts("from a") }; done.send(nil) }
    spawn { Conchula.with_context(b) { Conchula.puts("from b #{Conchula.context["X"]?}") }; done.send(nil) }
    2.times { done.receive }
    read_a.gets.should eq("from a")
    read_b.gets.should eq("from b 1")
    b.path("x").should eq("/tmp/x")
    Conchula.context.should be(Conchula::Context::PROCESS)
  end
end

describe Session::Server do
  it "gives a named pane to a guest, sends it the size and keys, and shows its view" do
    model, listener, path = server
    fake = Fake.new("MENU")
    pump(model, model.update(Session::StartMsg.new(guest("menu", fake))))
    fake.size.should eq({10, 6})
    model.view.lines.first.should end_with("MENU      ")
    model.panes.focused.try(&.name).should eq("menu")
    model.update(key("j"))
    fake.keys.should eq(%w(j))
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "ends a guest that quits and gives the focus back" do
    model, listener, path = server
    g = guest("menu")
    pump(model, model.update(Session::StartMsg.new(g)))
    pump(model, model.update(key("enter")))
    outcome(g).should eq(Session::Outcome::Quit)
    model.panes.focused.try(&.name).should eq("log")
    model.view.lines.first.should_not contain("GUEST")
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "adds a pane for an unknown name and removes it when the guest ends" do
    model, listener, path = server("log")
    g = guest("extra")
    pump(model, model.update(Session::StartMsg.new(g)))
    model.panes["extra"]?.should_not be_nil
    pump(model, model.update(Session::EndMsg.new(g, Session::Outcome::Gone)))
    outcome(g).should eq(Session::Outcome::Gone)
    model.panes["extra"]?.should be_nil
    model.panes.focused.try(&.name).should eq("log")
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "queues a second guest of a pane until the first ends" do
    model, listener, path = server
    first, second = Fake.new("ONE"), Fake.new("TWO")
    a, b = guest("menu", first), guest("menu", second)
    pump(model, model.update(Session::StartMsg.new(a)))
    pump(model, model.update(Session::StartMsg.new(b)))
    model.view.lines.first.should contain("ONE")
    second.size.should be_nil
    pump(model, model.update(Session::EndMsg.new(a, Session::Outcome::Timeout)))
    model.view.lines.first.should contain("TWO")
    second.size.should eq({10, 6})
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  {"x" => "boom", "y" => "late boom"}.each do |name, error|
    it "ends a guest whose model raises (#{error}) and keeps serving" do
      model, listener, path = server
      g = guest("menu")
      pump(model, model.update(Session::StartMsg.new(g)))
      pump(model, model.update(key(name)))
      outcome(g).should eq(Session::Outcome::Crash)
      g.error.should eq(error)
      model.panes.focused.try(&.name).should eq("log")
      model.view.lines.first.should_not contain("GUEST")
    ensure
      listener.try &.close
      path.try { |p| File.delete?(p) }
    end
  end

  it "runs a program a guest hands the terminal to in its pane, then answers the guest" do
    model, listener, path = server
    g = guest("menu")
    pump(model, model.update(Session::StartMsg.new(g)))
    pump(model, model.update(key("e")))
    model.view.should contain("EXEC true")
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "ends the program a guest handed the terminal to when the guest goes" do
    model, listener, path = server
    g = guest("menu")
    pump(model, model.update(Session::StartMsg.new(g)))
    slot = model.panes["menu"].model.as(Session::Slot)
    cmd = model.update(key("s"))
    pump(model, cmd, 10) # runs the exec request without waiting on the terminal's reads
    term = slot.overlay.not_nil![0]
    leaf = model.panes["menu"]
    pump(model, model.update(Conchula::TUI::PaneMsg.new(leaf.id, Session::GuestMsg.new(g, Conchula::TUI::QuitMsg.new))), 10)
    slot.overlay.should be_nil
    term.process.wait.signal_exit?.should be_true
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "leaves the focus where it is for guests that read no keys" do
    model, listener, path = server
    pump(model, model.update(Session::StartMsg.new(guest("menu", input: false))))
    model.panes.focused.try(&.name).should eq("log")
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "answers info with the log terminal" do
    model, listener, path = server
    ours, theirs = UNIXSocket.pair
    model.update(Session::RequestMsg.new(Session::Request.new(ours, JSON.parse(%({"t":"info"})), [] of Int32)))
    JSON.parse(theirs.gets.not_nil!)["log"].as_s.should eq("/dev/null")
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end
end

describe "the conchula client" do
  it "sends its arguments, pane, directory, environment and streams, and exits with the status" do
    pending!("make client first") unless File.exists?(CLIENT)
    bad = String.new(Bytes[0x66, 0xff, 0x22])
    with_client(["choose", bad], {"CONCHULA_PANE" => "menu", "CONCHULA_X" => "a\tb"}, "piped") do |request, process, _|
      any = request.any.not_nil!
      any["t"].should eq("run")
      any["argv"].as_a.map(&.as_s).should eq(["choose", "f\uFFFD\""])
      any["pane"].should eq("menu")
      any["cwd"].as_s.should eq(File.realpath(Dir.tempdir))
      any["env"]["CONCHULA_X"].should eq("a\tb")
      request.fds.size.should eq(3)
      stdin = IO::FileDescriptor.new(request.fds[0])
      stdin.gets_to_end.should eq("piped")
      stdout = IO::FileDescriptor.new(request.fds[1])
      stdout.print "answer"
      stdout.close
      request.fds[1..].each { |fd| LibC.close(fd) }
      stdin.close
      request.socket.write_byte(7_u8)
      request.socket.close
      process.output.gets_to_end.should eq("answer")
      process.wait.exit_code.should eq(7)
    end
  end

  it "falls back to gum's variables" do
    pending!("make client first") unless File.exists?(CLIENT)
    with_client(["choose"], {"GUM_PANE" => "side"}, variable: "GUM_SESSION") do |request, process, _|
      request.any.not_nil!["pane"].should eq("side")
      request.fds.each { |fd| LibC.close(fd) }
      request.socket.close
      process.wait
    end
  end

  it "prefers its own variables to gum's" do
    pending!("make client first") unless File.exists?(CLIENT)
    env = {"CONCHULA_PANE" => "menu", "GUM_PANE" => "side", "GUM_SESSION" => "/nonexistent"}
    with_client(["choose"], env) do |request, process, _|
      request.any.not_nil!["pane"].should eq("menu")
      request.fds.each { |fd| LibC.close(fd) }
      request.socket.close
      process.wait
    end
  end

  it "fails when the session ends without an answer" do
    pending!("make client first") unless File.exists?(CLIENT)
    with_client(["choose"], {} of String => String) do |request, process, err|
      request.fds.each { |fd| LibC.close(fd) }
      request.socket.close
      process.wait.exit_code.should eq(1)
      err.to_s.should eq("conchula: session ended\n")
    end
  end

  it "runs conchula-service outside a session" do
    pending!("build bin/conchula and bin/conchula-service first") unless File.exists?(CLIENT) && File.exists?(SERVICE)
    text = IO::Memory.new
    Process.run(CLIENT, ["--version"], output: text, env: {"CONCHULA_SESSION" => ""}).success?.should be_true
    text.to_s.should start_with("conchula version")
  end
end
