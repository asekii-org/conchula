require "./spec_helper"

private alias Events = Conchula::Commands::Session::Events

private def listen(events : Events, name : String? = nil, count = 0) : UNIXSocket
  ours, theirs = UNIXSocket.pair
  events.listen(ours, name ? [name] : [] of String, count)
  theirs.read_timeout = 2.seconds
  theirs
end

private def data(socket : UNIXSocket) : String?
  socket.gets.try { |line| JSON.parse(line)["data"].as_s }
end

describe Conchula::Commands::Session::Events do
  it "sends an event to everyone listening for it" do
    events = Events.new
    one, two, other = listen(events, "saved"), listen(events), listen(events, "closed", count: 1)
    events.emit("saved", "a b")
    data(one).should eq("a b")
    data(two).should eq("a b")
    events.emit("closed", "last")
    data(other).should eq("last")
    other.gets.should be_nil
  end

  it "holds events for a listener that comes later, in order" do
    events = Events.new
    3.times { |i| events.emit("n", i.to_s) }
    3.times { |i| data(listen(events, "n", count: 1)).should eq(i.to_s) }
  end

  it "holds the newest events only" do
    events = Events.new
    (Events::HELD + 5).times { |i| events.emit("n", i.to_s) }
    data(listen(events)).should eq("5")
  end

  it "keeps an event whose listener died for the next one" do
    events = Events.new
    listen(events, "n").close
    events.emit("n", "1")
    events.emit("n", "2")
    Fiber.yield
    later = listen(events, "n")
    data(later).should eq("1")
    data(later).should eq("2")
  end

  it "cuts off a listener that does not read without waiting for it" do
    events = Events.new
    slow, quick = listen(events, "n"), listen(events, "end")
    (Events::QUEUED * 2).times { events.emit("n", "x" * 1000) }
    events.emit("end", "done")
    data(quick).should eq("done")
    read = 0
    while slow.gets
      read += 1
    end
    read.should be < Events::QUEUED * 2
  end

  it "ends every listener on close" do
    events = Events.new
    socket = listen(events)
    events.close
    socket.gets.should be_nil
  end
end

private def session(*argv, env = {} of String => String) : {Int32, String, String}
  input, feed = IO.pipe
  feed.close
  result, output = IO.pipe
  problems, errors = IO.pipe
  status = Conchula.with_context(Conchula::Context.new(input, output, errors, {"TERM" => "dumb", "NO_COLOR" => "1"}.merge(env))) do
    Conchula.main(["session", *argv])
  end
  output.close
  errors.close
  {status, result.gets_to_end, problems.gets_to_end}
end

# Serves events on a socket the way the session's server does.
private def with_session(&)
  path = File.tempname("conchula-events", ".sock")
  listener = UNIXServer.new(path)
  events = Events.new
  spawn do
    while socket = listener.accept?
      request = JSON.parse(socket.gets.not_nil!)
      if request["t"] == "emit"
        events.emit(request["name"].as_s, request["data"].as_s)
        socket.puts "{}"
        socket.close
      else
        events.listen(socket, request["names"].as_a.map(&.as_s), request["count"].as_i)
      end
    end
  end
  yield({"CONCHULA_SESSION" => path}, events)
ensure
  listener.try &.close
end

describe "conchula session emit and events" do
  it "prints the name and data of each event" do
    with_session do |env|
      session("emit", "saved", "my file.txt", env: env).should eq({0, "", ""})
      session("emit", "closed", env: env)
      session("events", "--count", "2", env: env).should eq({0, "saved my file.txt\nclosed\n", ""})
    end
  end

  it "times out with 124" do
    with_session do |env|
      status, output, _ = session("events", "never", "--timeout", "50ms", env: env)
      status.should eq(124)
      output.should be_empty
    end
  end

  it "fails when the session ends first" do
    with_session do |env, events|
      spawn { sleep 50.milliseconds; events.close }
      status, _, errors = session("events", env: env)
      status.should eq(1)
      errors.should contain("the session ended")
    end
  end

  it "refuses names of several words and data of several lines" do
    session("emit", "two words").should eq({1, "", "an event's name must be one word\n"})
    session("emit", "name", "a\nb").should eq({1, "", "an event's data must be one line\n"})
  end

  it "needs a session" do
    session("emit", "x")[2].should contain("no session: CONCHULA_SESSION is not set")
  end
end
