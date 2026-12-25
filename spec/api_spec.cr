require "./spec_helper"

private ONLY = {select_if_one: true, show_help: false, timeout: 1.second}

describe "Conchula.choose" do
  it "returns one option, or a list with a limit" do
    typeof(Conchula.choose(["a"])).should eq(String?)
    typeof(Conchula.choose(["a"], limit: 3)).should eq(Array(String))
    typeof(Conchula.choose(["a"], limit: nil)).should eq(Array(String))
    Conchula.choose(["a"], **ONLY).should eq("a")
    Conchula.choose(["a"], **ONLY, limit: 3).should eq(["a"])
    Conchula.choose({"a"}, **ONLY, limit: nil).should eq(["a"])
  end

  it "returns the value of a labelled option" do
    Conchula.choose(["Label:value"], **ONLY, label_delimiter: ":").should eq("value")
    expect_raises(Conchula::Error, "invalid option format") { Conchula.choose(["x"], label_delimiter: ":") }
  end

  it "refuses an empty list and a height of 0" do
    expect_raises(Conchula::Error, "no options to choose from") { Conchula.choose([] of String) }
    expect_raises(Conchula::Error, "height must be positive") { Conchula.choose(%w[a b], height: 0) }
  end

  it "takes styles whole or by field" do
    Conchula.choose(["a"], **ONLY, cursor_style: Conchula::Style.new.bold, padding: {0, 1},
      item_style: {foreground: "212", border: :rounded, padding: {0, 1}}).should eq("a")
    expect_raises(ArgumentError, "unknown border 'round'") { Conchula.choose(["a"], item_style: {border: :round}) }
  end
end

describe "Conchula.confirm" do
  it "returns a Bool" do
    typeof(Conchula.confirm).should eq(Bool)
    typeof(Conchula.confirm("Deploy?", default: false, prompt_style: {bold: false})).should eq(Bool)
  end
end

describe "Conchula.filter" do
  it "returns the option or a list, depending on limit" do
    one = Conchula.filter(%w[dev prod], **ONLY, value: "pro")
    one.should eq "prod"
    typeof(one).should eq(String?)
    many = Conchula.filter(%w[dev prod], **ONLY, limit: nil, value: "pro")
    many.should eq ["prod"]
    typeof(many).should eq(Array(String))
  end

  it "refuses an empty list" do
    expect_raises(Conchula::Error, "no options to filter") { Conchula.filter([] of String) }
  end
end

describe "Conchula.input" do
  it "returns a line or nil" do
    typeof(Conchula.input(placeholder: "Name", char_limit: 40, cursor_mode: :hide, prompt_style: {bold: true})).should eq(String?)
  end

  it "refuses an unknown cursor mode" do
    expect_raises(ArgumentError, "blnk") { Conchula.input(cursor_mode: :blnk) }
  end
end

describe "Conchula.write" do
  it "returns a text or nil" do
    typeof(Conchula.write(height: 3, cursor_mode: "static", show_line_numbers: true)).should eq(String?)
  end
end

describe "Conchula.file" do
  it "returns a path or nil" do
    typeof(Conchula.file).should eq(String?)
    typeof(Conchula.file(Path["src"], all: true, directory: true)).should eq(String?)
  end

  it "refuses to pick neither files nor directories" do
    expect_raises(Conchula::Error, "neither files nor directories") { Conchula.file(file: false) }
  end
end

describe "Conchula.table" do
  it "returns a row or nil" do
    typeof(Conchula.table([%w[name age], %w[ann 30]], widths: [10, 4], header_style: {bold: true})).should eq(Array(String)?)
    typeof(Conchula.table([{"ann", "30"}], columns: %w[name age])).should eq(Array(String)?)
  end

  it "refuses rows without columns and rows with too many" do
    expect_raises(Conchula::Error, "no columns") { Conchula.table([] of Array(String)) }
    expect_raises(Conchula::Error, "invalid number of columns") { Conchula.table([%w[a b]], columns: %w[one]) }
  end
end

describe "Conchula.style" do
  it "returns the styled text" do
    typeof(Conchula.style("a")).should eq(String)
    Conchula.style("a", border: :rounded, padding: {0, 1}).should eq("╭───╮\n│ a │\n╰───╯")
  end

  it "trims lines on request" do
    Conchula.style("  a  ", trim: true).should eq("a")
  end
end

describe "Conchula.join" do
  it "joins side by side unless vertical" do
    typeof(Conchula.join(%w[a b])).should eq(String)
    Conchula.join(%w[a b]).should eq("ab")
    Conchula.join(%w[a b], vertical: true).should eq("a\nb")
  end

  it "rejects an unknown alignment" do
    expect_raises(ArgumentError) { Conchula.join(%w[a b], align: "sideways") }
  end
end

describe "Conchula.format" do
  it "returns the formatted text" do
    typeof(Conchula.format("a")).should eq(String)
    Conchula.format(":tada:", type: "emoji").should contain("🎉")
  end
end

describe "Conchula.log" do
  it "appends to a file and survives fatal" do
    path = File.tempname("conchula", ".log")
    begin
      Conchula.log("kept", {port: 80}, level: "fatal", formatter: "json", file: path)
      Conchula.log("dropped", level: "info", min_level: "error", file: path)
      lines = File.read_lines(path)
      lines.size.should eq(1)
      record = JSON.parse(lines[0])
      record["msg"].should eq("kept")
      record["level"].should eq("fatal")
    ensure
      File.delete?(path)
    end
  end
end

describe "Conchula.status" do
  it "shows a failed, slow command" do
    typeof(Conchula.status).should eq(String)
    text = Conchula.status(directory: "/", exit_code: 3, duration: 5.seconds)
    text.should contain("3")
    text.should contain("5.0s")
  end

  it "hides a command faster than the minimum" do
    Conchula.status(directory: "/", duration: 500.milliseconds).should eq(Conchula.status(directory: "/"))
  end
end

describe "Conchula.pager" do
  it "takes text and returns nothing" do
    typeof(Conchula.pager("a", soft_wrap: false, timeout: 1.second)).should eq(Nil)
  end
end

describe "Conchula.spin" do
  it "returns the value of the block" do
    value = Conchula.spin(title: "Adding") { 40 + 2 }
    typeof(value).should eq(Int32)
    value.should eq(42)
  end

  it "returns nil from a block without a value" do
    Conchula.spin { nil }.should be_nil
  end

  it "keeps a union type" do
    value = Conchula.spin(title_style: {bold: true}) { ARGV.size > 1_000 ? 1 : "one" }
    typeof(value).should eq(Int32 | String)
    value.should eq("one")
  end

  it "raises what the block raises" do
    expect_raises(ArgumentError, "broken") do
      Conchula.spin { ARGV.size > 1_000 ? 1 : raise ArgumentError.new("broken") }
    end
  end

  it "takes a block that always raises" do
    expect_raises(ArgumentError, "broken") do
      Conchula.spin { raise ArgumentError.new("broken") }
    end
  end

  it "raises after the timeout" do
    expect_raises(Conchula::TimedOut) do
      Conchula.spin(timeout: 50.milliseconds) { sleep 2.seconds }
    end
  end
end

describe "Conchula.term" do
  it "returns the exit status of the program" do
    status = Conchula.term(["sh", "-c", "exit 3"])
    typeof(status).should eq(Int32)
    status.should eq(3)
  end
end

describe "Conchula.session" do
  it "returns the value of the block" do
    value = Conchula.session { |_| 42 }
    typeof(value).should eq(Int32)
    value.should eq(42)
  end

  it "returns the values of blocks run in panes" do
    values = Conchula.session(layout: "row(box(a), box(b))") do |s|
      first = s.spawn("a") { 1 }
      second = s.spawn("b") { "two" }
      {first.value, second.value, first.value, s.pane("a") { :three }}
    end
    typeof(values).should eq(Tuple(Int32, String, Int32, Symbol))
    values.should eq({1, "two", 1, :three})
  end

  it "returns the exit status of a program" do
    Conchula.session { |s| {s.run("sh", ["-c", "exit 3"]), s.run("true")} }.should eq({3, 0})
  end

  it "passes events on, with those sent before anyone listened" do
    heard = [] of {String, String}
    Conchula.session do |s|
      s.emit("built", "app")
      s.emit("other")
      s.emit("done")
      s.events("built", "done", count: 2) { |name, data| heard << {name, data} }
    end
    heard.should eq([{"built", "app"}, {"done", ""}])
  end

  it "yields every event without names" do
    heard = [] of String
    Conchula.session do |s|
      s.emit("one")
      s.emit("two")
      s.events(count: 2) { |name, _| heard << name }
    end
    heard.should eq(["one", "two"])
  end

  it "raises TimedOut when no event comes in time" do
    expect_raises(Conchula::TimedOut) do
      Conchula.session { |s| s.events("never", timeout: 50.milliseconds) { |_, _| } }
    end
  end

  it "refuses event names, data and counts that can't be used" do
    expect_raises(Conchula::Error, "one word") { Conchula.session(&.emit("two words")) }
    expect_raises(Conchula::Error, "one line") { Conchula.session(&.emit("name", "a\nb")) }
    expect_raises(ArgumentError, "negative") { Conchula.session { |s| s.events(count: -1) { |_, _| } } }
  end

  it "raises what the block, a pane or a task raises" do
    expect_raises(ArgumentError, "block") { Conchula.session { |_| raise ArgumentError.new("block") } }
    expect_raises(ArgumentError, "pane") { Conchula.session { |s| s.pane { raise ArgumentError.new("pane") } } }
    expect_raises(ArgumentError, "task") { Conchula.session { |s| s.spawn { raise ArgumentError.new("task") }.value } }
  end

  it "refuses a bad layout and a session in a session" do
    expect_raises(Conchula::Error, "layout") { Conchula.session(layout: "row(") { |_| 1 } }
    expect_raises(Conchula::Error, "already in a session") do
      Conchula.session { |_| Conchula.session { |_| 1 } }
    end
  end
end

describe "a declared command" do
  {% for name, command in {Choose: "choose", Confirm: "confirm", FilePicker: "file", Filter: "filter", Input: "input", Table: "table", Write: "write", Format: "format", Join: "join", Log: "log",
                           Pager: "pager", StatusCommand: "status", StyleCommand: "style",
                           Spin: "spin", TermCommand: "term", Session: "session"} %}
    it "has the same defaults in both interfaces for {{command.id}}" do
      parsed = Conchula.app.parse({{command == "session" ? ["session", "run", "text"] : %w[join log spin].includes?(command) ? [command, "text"] : [command]}}, {} of String => String).as(Conchula::CLI::Values)
      settings = Conchula::Commands::{{name.id}}::Settings
      settings.new(parsed).should eq(settings.new)
    end
  {% end %}
end

describe "Conchula::Style#merge" do
  it "changes the given fields and keeps the others" do
    base = Conchula::Style.new.bold.foreground("1")
    base.merge(foreground: "2").should eq(Conchula::Style.new.bold.foreground("2"))
    base.merge(bold: false, align: "center", margin: 1).should eq(base.bold(false).align(Conchula::Pos::CENTER).margin(1))
  end
end
