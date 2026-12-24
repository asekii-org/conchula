require "./spec_helper"

describe Conchula::GoFmt do
  it "formats Go verbs" do
    Conchula::GoFmt.sprintf("%s|%5d|%-4s|%v", ["a", 3_i64, "b", nil] of Conchula::GoFmt::Arg).should eq("a|    3|b   |<nil>")
  end

  it "reports missing and extra arguments" do
    Conchula::GoFmt.sprintf("%s %s", ["a"]).should eq("a %!s(MISSING)")
    Conchula::GoFmt.sprintf("%s", ["a", "b"]).should eq("a%!(EXTRA string=b)")
  end
end
