require "./spec_helper"
require "file_utils"

describe Conchula::Env do
  it "reads a variable under its own name first, then gum's" do
    Conchula::Env.fetch({"CONCHULA_PANE" => "a", "GUM_PANE" => "b"}, "CONCHULA_PANE").should eq("a")
    Conchula::Env.fetch({"GUM_PANE" => "b"}, "CONCHULA_PANE").should eq("b")
    Conchula::Env.fetch({"CONCHULA_PANE" => "", "GUM_PANE" => "b"}, "CONCHULA_PANE").should eq("")
    Conchula::Env.fetch({} of String => String, "CONCHULA_PANE").should be_nil
  end

  it "leaves other variables alone" do
    Conchula::Env.fetch({"GUM_HOME" => "x"}, "HOME").should be_nil
  end

  it "names a session under both prefixes" do
    Conchula::Env.session("s", "l").should eq({
      "CONCHULA_SESSION" => "s", "CONCHULA_SESSION_LOG" => "l", "GUM_SESSION" => "s", "GUM_SESSION_LOG" => "l",
      "CONCHULA_HOST_PANE" => "",
    })
  end

  it "gives flags their value from gum's variables" do
    app = Conchula.app
    parse = ->(env : Hash(String, String)) { app.parse(%w(choose a b), env).as(Conchula::CLI::Values) }
    parse.call({"GUM_CHOOSE_HEADER" => "old"}).string("header").should eq("old")
    parse.call({"CONCHULA_CHOOSE_HEADER" => "new", "GUM_CHOOSE_HEADER" => "old"}).string("header").should eq("new")
  end
end

describe "Conchula::Commands::Shell.history_path" do
  it "goes on with gum's history until it has its own" do
    state = File.join(Dir.tempdir, "conchula-spec-#{Process.pid}-#{Random.rand(1_000_000)}")
    own = File.join(state, "conchula", "shell_history")
    gum = File.join(state, "gum", "shell_history")
    context = Conchula::Context.new(STDIN, STDOUT, STDERR, {"XDG_STATE_HOME" => state}, Dir.tempdir)
    Conchula.with_context(context) do
      Conchula::Commands::Shell.history_path("").should eq(own)
      Dir.mkdir_p(File.dirname(gum))
      File.touch(gum)
      Conchula::Commands::Shell.history_path("").should eq(gum)
      Dir.mkdir_p(File.dirname(own))
      File.touch(own)
      Conchula::Commands::Shell.history_path("").should eq(own)
    end
  ensure
    FileUtils.rm_rf(state) if state
  end
end
