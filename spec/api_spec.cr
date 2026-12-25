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

describe "a declared command" do
  it "has the same defaults in both interfaces" do
    app = Conchula.app
    Conchula::Commands::Choose::Settings.new(app.parse(["choose"], {} of String => String).as(Conchula::CLI::Values))
      .should eq(Conchula::Commands::Choose::Settings.new)
    Conchula::Commands::Confirm::Settings.new(app.parse(["confirm"], {} of String => String).as(Conchula::CLI::Values))
      .should eq(Conchula::Commands::Confirm::Settings.new)
  end
end

describe "Conchula::Style#merge" do
  it "changes the given fields and keeps the others" do
    base = Conchula::Style.new.bold.foreground("1")
    base.merge(foreground: "2").should eq(Conchula::Style.new.bold.foreground("2"))
    base.merge(bold: false, align: "center", margin: 1).should eq(base.bold(false).align(Conchula::Pos::CENTER).margin(1))
  end
end
