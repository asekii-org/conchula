require "./spec_helper"

private alias Session = Conchula::Commands::Session

private def leaf_names(node : Conchula::TUI::Node) : Array(String)
  names = [] of String
  node.each_leaf { |l| names << l.name }
  names
end

private def server(layout = "row(log, menu:10)", border = Conchula::Style.new.foreground("240")) : {Session::Server, UNIXServer, String}
  path = File.join(Dir.tempdir, "conchula-spec-#{Process.pid}-#{Random.rand(1_000_000)}.sock")
  listener = UNIXServer.new(path)
  pty = Conchula::Term::Pty.new(80, 24)
  model = Session::Server.new(Session::Layout.parse(layout), listener, pty, "/dev/null", border: border)
  model.update(Conchula::TUI::ResizeMsg.new(40, 6))
  {model, listener, path}
end

# A model that records what it gets and quits on enter.
private class Fake < Conchula::TUI::Model
  getter keys = [] of String
  getter clicks = [] of {Int32, Int32}
  getter size : {Int32, Int32}? = nil

  def initialize(@text : String = "GUEST")
  end

  def update(msg : Conchula::TUI::Msg) : Conchula::TUI::Cmd?
    case msg
    when Conchula::TUI::ResizeMsg
      @size = {msg.width, msg.height}
    when Conchula::TUI::MouseMsg
      @clicks << {msg.x, msg.y}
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

# A model that accepts drags and has a text cursor.
private class DropZone < Conchula::TUI::Model
  getter drags = [] of {Int32, Int32}

  def update(msg : Conchula::TUI::Msg) : Conchula::TUI::Cmd?
    return nil unless msg.is_a?(Conchula::TUI::DragMsg)
    @drags << {msg.x, msg.y}
    Conchula::TUI::DragDrop.accept_cmd(["text/plain"])
  end

  def view : String
    "ZONE"
  end

  def text_cursor : Conchula::TUI::TextCursor?
    Conchula::TUI::TextCursor.new(2, 1)
  end
end

private def guest(pane : String?, model = Fake.new, input = true) : Session::Guest
  Session::Guest.new(model, Conchula::Context.new(STDIN, STDOUT, STDERR), pane, input: input)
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
  listener.read_timeout = 5.seconds
  err = IO::Memory.new
  # The specs may run in a session pane themselves.
  vars = {"CONCHULA_HOST_PANE" => nil, "CONCHULA_PANE" => nil, "CONCHULA_SESSION" => nil} of String => String?
  vars.merge!(env)
  vars[variable] = path
  process = Process.new(CLIENT, argv, env: vars, input: IO::Memory.new(input),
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

  it "reads where a stack shows its titles" do
    titles = ->(text : String) { Session::Layout.parse(text).as(Conchula::TUI::Stack).titles }
    titles.call("stack(a, b)").tabs?.should be_true
    titles.call("stack(a, b, titles=tabs)").tabs?.should be_true
    titles.call("stack(a, b, titles=rows)").rows?.should be_true
  end

  it "defaults to a log pane" do
    leaf_names(Session::Layout.parse("")).should eq(%w(log))
  end

  it "rejects bad text and repeated panes" do
    expect_raises(Conchula::Error, /expected/) { Session::Layout.parse("row(a,") }
    expect_raises(Conchula::Error, /unexpected/) { Session::Layout.parse("a b") }
    expect_raises(Conchula::Error, /twice/) { Session::Layout.parse("row(a, a)") }
  end

  it "puts a box around a pane or layout" do
    box = Session::Layout.parse("box(menu)").as(Conchula::TUI::Split)
    leaf_names(box).should eq(%w(menu))
    box.frame.should eq(Conchula::Border::ROUNDED)
    box.padding.should eq({0, 0, 0, 0})

    text = %q(box(column(a, b), border=thick, title="Deploy, now (1)", padding="0 1"):30)
    box = Session::Layout.parse(text).as(Conchula::TUI::Split)
    leaf_names(box).should eq(%w(a b))
    box.frame.should eq(Conchula::Border::THICK)
    box.heading.should eq("Deploy, now (1)")
    box.padding.should eq({0, 1, 0, 1})
    box.size.should eq(Conchula::TUI::Size.cells(30))
  end

  it "reads options on rows and columns" do
    row = Session::Layout.parse("row(a, b, gap=2, border=double, title='It is', padding='1 2 3 4')").as(Conchula::TUI::Split)
    row.gap.should eq(2)
    row.frame.should eq(Conchula::Border::DOUBLE)
    row.heading.should eq("It is")
    row.padding.should eq({1, 2, 3, 4})

    column = Session::Layout.parse("column( a , b , gap = 0 , padding = 1 )").as(Conchula::TUI::Split)
    column.axis.should eq(Conchula::TUI::Axis::Column)
    column.gap.should eq(0)
    column.framed?.should be_false
    column.padding.should eq({1, 1, 1, 1})
    Session::Layout.parse("row(a, b)").as(Conchula::TUI::Split).gap.should be_nil
  end

  it "reads size limits" do
    size = Conchula::TUI::Size
    node = Session::Layout.parse("row(a:40%:20..60, b:1fr:20.., c:2fr:..60, d:9:0..5)").as(Conchula::TUI::Split)
    node.children.map(&.size).should eq([size.ratio(0.4, min: 20, max: 60), size.fill(min: 20), size.fill(2.0, max: 60),
                                         size.cells(9, max: 5)])
  end

  it "keeps box and option names usable as pane names" do
    leaf_names(Session::Layout.parse("row(box, gap:3, title, border, padding)")).should eq(%w(box gap title border padding))
  end

  {
    "row(gap=1)"                   => "expected a pane before gap= at 5",
    "row(a, gap=1, b)"             => "panes come before options at 15",
    "row(a, gap=1, gap=2)"         => "gap is given twice at 15",
    "row(a, b, gap=-1)"            => "gap takes a number of cells up to 9999 at 15",
    "row(a, b, gap=99999999999)"   => "gap takes a number of cells up to 9999 at 15",
    "row(a, b, gap=)"              => "expected a value for gap at 15",
    "row(a, b, color=1)"           => "unknown option color, as row takes border, title, padding, gap at 11",
    "stack(a, b, gap=1)"           => "unknown option gap, as stack takes titles at 13",
    "stack(a, b, titles=x)"        => "titles takes tabs, rows at 20",
    "box(a, gap=1)"                => "unknown option gap, as box takes border, title, padding at 8",
    "box(a, b)"                    => "box holds a single pane or layout at 8",
    "box()"                        => "expected a pane name or row, column, stack, box at 5",
    "box(a, border=round)"         => "border takes double, hidden, none, normal, rounded, thick at 15",
    "box(a, padding='1 2 3')"      => "padding takes 1, 2 or 4 numbers of cells up to 9999 at 16",
    "box(a, padding=x)"            => "padding takes 1, 2 or 4 numbers of cells up to 9999 at 16",
    "box(a, title=\"x)"            => "unclosed quote at 14",
    "box(a, title=\"x\ny\")"       => "title takes a single line of plain text at 14",
    "box(a, title=x, border=none)" => "title needs a border at 8",
    "row(a, title=x)"              => "title needs a border at 8",
    "a:10:20"                      => "expected limits such as 20..60 at 6",
    "a:10:.."                      => "expected limits such as 20..60 at 6",
    "a:10:9..3"                    => "the limit 9..3 ends below its start at 6",
    "a:10:1..99999"                => "a limit is at most 9999 cells at 9",
    "a:99999999999"                => "the size is too large at 3",
  }.each do |text, message|
    it "rejects #{text.inspect}" do
      error = expect_raises(Conchula::Error) { Session::Layout.parse(text) }
      error.message.to_s.should contain(message)
    end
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

describe Session do
  it "rejects a bad layout before starting a server" do
    values = Conchula.app.parse(["session", "start", "--layout", "row(log, box(a, b))"], {} of String => String)
    expect_raises(Conchula::Error, /^layout: /) { Session.start(values.as(Conchula::CLI::Values)) }
  end

  it "reads the border flags from the environment" do
    values = Conchula.app.parse(["session", "run", "true"], {"CONCHULA_SESSION_BORDER_FOREGROUND" => "99"})
    values.as(Conchula::CLI::Values).string("border.foreground").should eq "99"
  end
end

describe Session::Slot do
  it "sends drags to its guest and passes the answers on to the program" do
    slot = Session::Slot.new("menu")
    base, zone = DropZone.new, DropZone.new
    slot.base = base
    slot.guest = guest("menu", zone)
    cmd = slot.update(Conchula::TUI::DragMsg.new(:moved, 3, 1, ["text/plain"]))
    answer = cmd.should_not(be_nil).call.should_not(be_nil)
    zone.drags.should eq([{3, 1}])
    base.drags.should be_empty
    slot.update(answer).should_not(be_nil).call.should be_a(Conchula::TUI::DragDrop::Request)
  end

  it "shows the text cursor of its guest, else of its base" do
    slot = Session::Slot.new("menu")
    slot.text_cursor.should be_nil
    slot.base = DropZone.new
    slot.text_cursor.try { |c| {c.x, c.y} }.should eq({2, 1})
    slot.guest = guest("menu", Fake.new)
    slot.text_cursor.should be_nil
  end
end

describe Session::Server do
  it "ends the commands in its panes when it stops" do
    pending!("make client first") unless File.exists?(CLIENT)
    model, listener, path = server
    with_client(["choose", "a", "b"], {"CONCHULA_PANE" => "menu"}) do |request, process, _|
      model.update(Session::RequestMsg.new(request))
      sleep 100.milliseconds
      process.terminated?.should be_false
      model.stopped
      ended = Channel(Int32).new(1)
      spawn { ended.send(process.wait.exit_code) }
      select
      when code = ended.receive
        code.should eq(130)
      when timeout(2.seconds)
        process.terminate
        fail "the command did not end"
      end
    end
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "draws dividers and boxes in the border style" do
    border = Conchula::Style.new.foreground("99")
    model, listener, path = server("row(log, box(menu):10)", border)
    begin
      view = model.view
      view.should contain(border.render("│"))
      view.should contain("38;5;99m╭")
      view.should_not contain("38;5;240m")
    ensure
      listener.close
      File.delete?(path)
    end
  end

  it "gives a named pane to a guest, sends it the size and keys, and shows its view" do
    model, listener, path = server
    fake = Fake.new("MENU")
    pump(model, model.update(Session::StartMsg.new(guest("menu", fake))))
    fake.size.should eq({10, 6})
    model.view.lines.first.should end_with("MENU      ")
    model.panes.focused.try(&.name).should eq("menu")
    model.update(Drive.key("j"))
    fake.keys.should eq(%w(j))
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "maps keys for the session before a guest maps them for its command" do
    model, listener, path = server
    fake = Fake.new("MENU")
    mapped = Conchula::TUI::KeyMap.parse(["x=j"]).wrap(model)
    pump(mapped, mapped.update(Session::StartMsg.new(guest("menu", Conchula::TUI::KeyMap.parse(["j=k"]).wrap(fake)))))
    mapped.update(Drive.key("x"))
    mapped.update(Drive.key("j"))
    fake.keys.should eq(%w(k k))
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "sends a guest the clicks on its pane, in the pane's cells" do
    model, listener, path = server
    fake = Fake.new("MENU")
    pump(model, model.update(Session::StartMsg.new(guest("menu", fake))))
    left = Drive.lines(model).first.index!("MENU")
    Drive.click(model, left + 2, 1)
    fake.clicks.should eq([{2, 1}, {2, 1}])
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "ends a guest that quits and gives the focus back" do
    model, listener, path = server
    g = guest("menu")
    pump(model, model.update(Session::StartMsg.new(g)))
    pump(model, model.update(Drive.key("enter")))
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

  it "tells a guest the pane it got" do
    model, listener, path = server
    named, focused, added = guest("menu"), guest(nil), guest("extra")
    pump(model, model.update(Session::StartMsg.new(focused)))
    pump(model, model.update(Session::StartMsg.new(named)))
    pump(model, model.update(Session::StartMsg.new(added)))
    {named, focused, added}.map(&.context.pane).should eq({"menu", "log", "extra"})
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
      pump(model, model.update(Drive.key(name)))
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
    pump(model, model.update(Drive.key("e")))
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
    cmd = model.update(Drive.key("s"))
    pump(model, cmd, 10) # runs the exec request without waiting on the terminal's reads
    term = slot.overlay.not_nil![0]
    leaf = model.panes["menu"]
    pump(model, model.update(Conchula::TUI::PaneMsg.new(leaf.id, Session::GuestMsg.new(g, Conchula::TUI::QuitMsg.new))), 10)
    slot.overlay.should be_nil
    term.wait.signal_exit?.should be_true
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

  {
    "names no pane"         => {"CONCHULA_PANE" => ""},
    "names the pane it has" => {"CONCHULA_PANE" => "shell"},
  }.each do |name, pane|
    it "runs conchula-service in a pane's program when it #{name}" do
      pending!("build bin/conchula and bin/conchula-service first") unless File.exists?(CLIENT) && File.exists?(SERVICE)
      path = File.join(Dir.tempdir, "conchula-spec-#{Process.pid}-#{Random.rand(1_000_000)}.sock")
      listener = UNIXServer.new(path)
      listener.read_timeout = 100.milliseconds
      process = Process.new(CLIENT, ["--version"], output: Process::Redirect::Pipe,
        env: {"CONCHULA_SESSION" => path, "CONCHULA_HOST_PANE" => "shell"}.merge(pane))
      # A client that connects waits for an answer, so look for a connection before reading its output.
      expect_raises(IO::TimeoutError) { listener.accept }
      process.output.gets_to_end.should start_with("conchula version")
      process.wait.success?.should be_true
    ensure
      process.try { |p| p.terminate unless p.terminated? }
      listener.try &.close
      path.try { |p| File.delete?(p) }
    end
  end

  {
    "another pane"         => {["choose"], {"CONCHULA_HOST_PANE" => "shell", "CONCHULA_PANE" => "menu"}},
    "a session of its own" => {["choose"], {"CONCHULA_HOST_PANE" => ""}},
    "the session command"  => {["session", "stop"], {"CONCHULA_HOST_PANE" => "shell"}},
  }.each do |name, (argv, env)|
    it "asks the session in a pane's program for #{name}" do
      pending!("make client first") unless File.exists?(CLIENT)
      with_client(argv, env) do |request, process, _|
        request.any.not_nil!["argv"].as_a.map(&.as_s).should eq(argv)
        request.fds.each { |fd| LibC.close(fd) }
        request.socket.close
        process.wait
      end
    end
  end

  it "runs conchula-service outside a session" do
    pending!("build bin/conchula and bin/conchula-service first") unless File.exists?(CLIENT) && File.exists?(SERVICE)
    text = IO::Memory.new
    Process.run(CLIENT, ["--version"], output: text, env: {"CONCHULA_SESSION" => ""}).success?.should be_true
    text.to_s.should start_with("conchula version")
  end
end

describe "Session::Server#host" do
  it "gives a context the named pane, or the focused one" do
    model, listener, path = server
    named = Conchula::Context.new(STDIN, STDOUT, STDERR)
    model.host(named, "menu")
    named.pane.should eq("menu")
    named.host.should_not be_nil
    focused = Conchula::Context.new(STDIN, STDOUT, STDERR)
    model.host(focused, nil)
    focused.pane.should eq("log")
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end
end

describe "a session run by a block" do
  it "is done once the block ends" do
    model, listener, path = server
    model.done?.should be_false
    model.update(Session::DoneMsg.new).should_not be_nil
    model.done?.should be_true
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end

  it "tells when the log changes size" do
    model, listener, path = server
    sizes = [] of {Int32, Int32}
    model.on_log_resize = ->(width : Int32, height : Int32) { sizes << {width, height}; nil }
    model.update(Conchula::TUI::ResizeMsg.new(60, 10))
    # The menu takes 10 columns, the separator one, and the status of the pager a row.
    sizes.last?.should eq({49, 9})
  ensure
    listener.try &.close
    path.try { |p| File.delete?(p) }
  end
end
