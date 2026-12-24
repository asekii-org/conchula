require "./spec_helper"

describe Conchula::Commands::Format do
  JSON.parse(File.read("#{FIXTURES}/templates.json")).as_a.each do |c|
    template = c["template"].as_s
    it "executes #{template.inspect} like gum" do
      if c["status"].as_i == 0
        Conchula::Commands::Format.template(template).should eq(c["stdout"].as_s)
      else
        error = expect_raises(Conchula::Error) { Conchula::Commands::Format.template(template) }
        error.message.should eq(c["stderr"].as_s)
      end
    end
  end
end

describe Conchula::GoFmt do
  it "formats Go verbs" do
    Conchula::GoFmt.sprintf("%s|%5d|%-4s|%v", ["a", 3_i64, "b", nil] of Conchula::GoFmt::Arg).should eq("a|    3|b   |<nil>")
  end

  it "reports missing and extra arguments" do
    Conchula::GoFmt.sprintf("%s %s", ["a"]).should eq("a %!s(MISSING)")
    Conchula::GoFmt.sprintf("%s", ["a", "b"]).should eq("a%!(EXTRA string=b)")
  end
end
