require "./spec_helper"

describe Conchula::CLI do
  app = Conchula.app

  Dir.glob("#{FIXTURES}/help/*.txt").sort.each do |path|
    base = File.basename(path, ".txt")
    name, _, width = base.partition('.')
    it "renders the help of #{name} at #{width.empty? ? "80" : width} columns like gum" do
      command = name == "root" ? nil : app[name]
      lines = app.help(command, {"COLUMNS" => width.empty? ? "80" : width})
      (lines.join('\n') + "\n").should eq(File.read(path))
    end
  end

  it "descends into subcommands" do
    values = app.parse(%w(completion zsh), {} of String => String)
    values.as(Conchula::CLI::Values).command.path.should eq("completion zsh")
  end

  it "reports a missing subcommand with the group's help" do
    expect_raises(Conchula::CLI::ParseError, %(expected one of "bash", "zsh", "fish")) do
      app.parse(%w(completion), {} of String => String)
    end
  end

  it "rejects an unknown subcommand" do
    expect_raises(Conchula::CLI::ParseError, "unexpected argument nope") do
      app.parse(%w(completion nope), {} of String => String)
    end
  end

  it "hands a style group to another command" do
    args = ["--border.foreground=", "--border.background=-1", "--border.bold=true", "--border.padding=1 2"]
    given = Conchula.app.parse(["session", "start"] + args, {} of String => String).as(Conchula::CLI::Values)
    env = {"CONCHULA_SESSION_BORDER_FOREGROUND" => "99"}
    passed = Conchula.app.parse(["session", "serve"] + given.style_args("border."), env).as(Conchula::CLI::Values)
    passed.style_args("border.").should eq given.style_args("border.")
    passed.string("border.foreground").should eq ""
    passed.string("border.background").should eq "-1"
    passed.bool("border.bold").should be_true
  end
end
