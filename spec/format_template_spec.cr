require "./spec_helper"

private def template(input : String) : String
  Conchula::Commands::Format.template(input)
end

private def template_error(input : String) : String
  expect_raises(Conchula::Error) { template(input) }.message.not_nil!
end

describe "Conchula::Commands::Format.template" do
  it "keeps text without segments" do
    template("plain $(text) and } alone").should eq("plain $(text) and } alone")
  end

  it "styles a segment with style flags" do
    template("{--bold done} in 1.2s").should eq("#{Conchula::Style.new.bold.render("done")} in 1.2s")
  end

  it "combines flags and joins words with spaces" do
    expected = Conchula::Style.new.foreground("212").italic.render("all good")
    template("{--foreground 212 --italic all good}!").should eq("#{expected}!")
  end

  it "takes flags with = and quoted words" do
    expected = Conchula::Style.new.foreground("#ff0000").render("it's {fine}")
    template(%q({--foreground=#ff0000 "it's {fine}"})).should eq(expected)
    template(%q({--foreground=#ff0000 it\'s \{fine\}})).should eq(expected)
  end

  it "styles several segments" do
    bold = Conchula::Style.new.bold
    template("{--bold a}-{--bold b}").should eq("#{bold.render("a")}-#{bold.render("b")}")
  end

  it "reads escaped braces as text" do
    template(%q(\{not a segment\} \x)).should eq(%q({not a segment} \x))
  end

  it "renders an empty segment as nothing" do
    template("a{}b").should eq("ab")
  end

  it "rejects unclosed, nested and unquoted segments" do
    template_error("a {--bold b").should eq("unable to parse template: unclosed { at offset 2")
    template_error(%q({--bold "b})).should eq(%q(unable to parse template: unmatched " in the segment at offset 0))
    template_error(%q({--bold b\)).should eq("unable to parse template: unclosed { at offset 0")
    template_error(%q({{ Bold "x" }})).should eq("unable to parse template: nested { at offset 1 in the segment at offset 0")
  end

  it "rejects flags style does not know" do
    template_error("{--nope x}").should start_with("unable to parse template: {--nope x}: ")
  end

  it "rejects help requests" do
    template_error("{--help}").should eq("unable to parse template: {--help} does not style text")
  end
end
