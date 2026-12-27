require "./spec_helper"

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

describe Conchula::TUI::KeyMap do
  it "reports entries without = or with unknown keys" do
    map_error("ctrl+j").should eq(%(--map: expected KEY=KEYS but got "ctrl+j"))
    map_error("ctrl+nope=down").should eq(%(--map: unknown key "ctrl+nope" in "ctrl+nope=down"))
    map_error("j=dwon").should eq(%(--map: unknown key "dwon" in "j=dwon"))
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
