require "./spec_helper"

private def parse(name : String) : String?
  Conchula::TUI::Key.parse(name).try(&.to_s)
end

private def map_error(*entries : String) : String
  expect_raises(Conchula::Error) { Conchula::TUI::KeyMap.parse(entries.to_a) }.message.not_nil!
end

# Records the keys it gets and quits on enter.
private class Recorder < Conchula::TUI::Model
  getter keys = [] of String

  def update(msg : Conchula::TUI::Msg) : Conchula::TUI::Cmd?
    return nil unless msg.is_a?(Conchula::TUI::KeyMsg)
    @keys << msg.key.to_s
    msg.key.to_s == "enter" ? Conchula::TUI::QUIT : nil
  end

  def view : String
    @keys.join(' ')
  end
end

describe "Conchula::TUI::Key.parse" do
  it "names keys the way bindings match them" do
    {
      "a" => "a", "G" => "G", "shift+g" => "G", "space" => "space", "ctrl+space" => "ctrl+space",
      "ctrl+j" => "ctrl+j", "alt+W" => "alt+shift+w", "alt+shift+w" => "alt+shift+w", "alt+<" => "alt+<",
      "shift+tab" => "shift+tab", "enter" => "enter", "shift+enter" => "shift+enter", "f12" => "f12",
      "+" => "+", "ctrl++" => "ctrl++", "pgdown" => "pgdown", "/" => "/",
      "ctrl+i" => "tab", "ctrl+m" => "enter", "ctrl+[" => "esc", "ctrl+alt+i" => "ctrl+alt+i",
    }.each do |name, expected|
      parse(name).should eq(expected)
    end
  end

  it "types the character of a plain key" do
    Conchula::TUI::Key.parse("G").not_nil!.char?.should eq('G')
    Conchula::TUI::Key.parse("space").not_nil!.char?.should eq(' ')
    Conchula::TUI::Key.parse("ctrl+a").not_nil!.char?.should be_nil
  end

  it "rejects unknown names and modifiers" do
    %w(nope ctrl+nope hyper+a +a ctrl+ ctrl+shift).each { |name| parse(name).should be_nil }
    parse("").should be_nil
  end
end

describe Conchula::TUI::KeyMap do
  it "presses the mapped keys in place of a key" do
    map = Conchula::TUI::KeyMap.parse(["ctrl+j=down", "s=: w enter", "q="])
    map[Drive.key("ctrl+j").key]?.not_nil!.map(&.to_s).should eq(["down"])
    map[Drive.key("s").key]?.not_nil!.map(&.to_s).should eq([":", "w", "enter"])
    map[Drive.key("q").key]?.not_nil!.should be_empty
    map[Drive.key("x").key]?.should be_nil
  end

  it "maps the = key" do
    Conchula::TUI::KeyMap.parse(["==enter"])[Drive.key("=").key]?.not_nil!.map(&.to_s).should eq(["enter"])
  end

  it "keeps the last entry for a key" do
    map = Conchula::TUI::KeyMap.parse(["j=down", "j=up"])
    map[Drive.key("j").key]?.not_nil!.map(&.to_s).should eq(["up"])
  end

  it "reports entries without = or with unknown keys" do
    map_error("ctrl+j").should eq(%(--map: expected KEY=KEYS but got "ctrl+j"))
    map_error("ctrl+nope=down").should eq(%(--map: unknown key "ctrl+nope" in "ctrl+nope=down"))
    map_error("j=dwon").should eq(%(--map: unknown key "dwon" in "j=dwon"))
  end

  it "leaves the model as it is when empty" do
    model = Recorder.new
    Conchula::TUI::KeyMap.new.wrap(model).should be(model)
  end

  it "gives the model the mapped keys without mapping them again" do
    model = Recorder.new
    mapped = Conchula::TUI::KeyMap.parse(["j=k", "k=j", "x=", "s=a b"]).wrap(model)
    Drive.press(mapped, "j", "k", "x", "s", "z")
    model.keys.should eq(%w(k j a b z))
    mapped.view.should eq("k j a b z")
  end

  it "stops at a key that ends the program" do
    model = Recorder.new
    mapped = Conchula::TUI::KeyMap.parse(["s=a enter b"]).wrap(model)
    mapped.update(Drive.key("s")).should eq(Conchula::TUI::QUIT)
    model.keys.should eq(%w(a enter))
  end

  it "maps the keys of a command's model" do
    model = Conchula::Commands::Confirm::Model.new(prompt: "Sure?", affirmative: "Yes", negative: "No", default: false,
      show_help: false, prompt_style: Conchula::Style.new, selected_style: Conchula::Style.new,
      unselected_style: Conchula::Style.new, padding: Drive::NO_PADDING)
    mapped = Conchula::TUI::KeyMap.parse(["o=y"]).wrap(model)
    Drive.press(mapped, "o").should eq(Conchula::TUI::QUIT)
    model.confirmation?.should be_true
  end
end

describe "conchula --map" do
  it "reads entries from the flag and the environment, and clears the map of commands without one" do
    context = Conchula::Context.new(STDIN, STDOUT, STDERR, {"CONCHULA_MAP" => "j=down,k=up"})
    app = Conchula.app
    Conchula.with_context(context) do
      context.key_map = Conchula::TUI::KeyMap.parse(["j=k"])
      app.run(%w(version-check 1.x), IO::Memory.new, IO::Memory.new, context.env) rescue nil
      context.key_map.empty?.should be_true
      values = app.parse(%w(confirm --map q=n), context.env).as(Conchula::CLI::Values)
      values.strings("map").should eq(["q=n"])
      values = app.parse(%w(confirm), context.env).as(Conchula::CLI::Values)
      values.strings("map").should eq(["j=down", "k=up"])
    end
  end

  it "reports a bad map before the command runs" do
    context = Conchula::Context.new(STDIN, STDOUT, STDERR, {} of String => String)
    stderr = IO::Memory.new
    Conchula.with_context(context) do
      expect_raises(Conchula::Error, %(--map: expected KEY=KEYS but got "nope")) do
        Conchula.app.run(%w(confirm --map nope), IO::Memory.new, stderr, context.env)
      end
    end
  end
end

describe "conchula --map for sessions and spin" do
  it "reads a session's map from its own variable, apart from the commands in its panes" do
    env = {"CONCHULA_MAP" => "a=b", "CONCHULA_SESSION_MAP" => "c=d"}
    app = Conchula.app
    %w(run start serve).each do |name|
      values = app.parse(["session", name] + (name == "run" ? ["--", "true"] : [] of String), env)
      values.as(Conchula::CLI::Values).strings("map").should eq(["c=d"])
    end
    app.parse(%w(spin -- true), env).as(Conchula::CLI::Values).strings("map").should eq(["a=b"])
  end

  it "maps the keys of a program's model, which a session guest takes" do
    context = Conchula::Context.new(STDIN, STDOUT, STDERR, {} of String => String)
    context.key_map = Conchula::TUI::KeyMap.parse(["x=enter"])
    model = Recorder.new
    Conchula.with_context(context) do
      program = Conchula::TUI::Program.new(model, input: false)
      program.model.update(Drive.key("x")).should eq(Conchula::TUI::QUIT)
    end
    model.keys.should eq(%w(enter))
    Conchula::TUI::Program.new(model, input: false).model.should be(model)
  end
end
