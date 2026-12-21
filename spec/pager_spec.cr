require "./spec_helper"
require "compress/gzip"

describe "Gum::Commands::Pager.file" do
  it "reads the file a path names" do
    path = File.tempname("pager", ".md")
    File.write(path, "# Hi\n")
    Gum::Commands::Pager.file(path).should eq("# Hi\n")
  ensure
    File.delete(path) if path && File.exists?(path)
  end

  it "gunzips .gz files" do
    path = File.tempname("pager", ".1.gz")
    File.open(path, "w") { |f| Compress::Gzip::Writer.open(f, &.print(".TH X 1\n")) }
    Gum::Commands::Pager.file(path).should eq(".TH X 1\n")
  ensure
    File.delete(path) if path && File.exists?(path)
  end

  it "returns nil for text that names no file" do
    Gum::Commands::Pager.file("just some text").should be_nil
    Gum::Commands::Pager.file(Dir.tempdir).should be_nil
    Gum::Commands::Pager.file("a\nb").should be_nil
  end

  it "reports gzip data it cannot read" do
    path = File.tempname("pager", ".gz")
    File.write(path, "x")
    expect_raises(Gum::Error, "unable to read #{path}: invalid gzip data") { Gum::Commands::Pager.file(path) }
  ensure
    File.delete(path) if path && File.exists?(path)
  end
end

describe "Gum::Commands::Pager.overlay" do
  it "draws the box over the middle of the screen" do
    base = (1..5).map { |i| "row#{i}-----" }.join('\n')
    out = Gum::Commands::Pager.overlay(base, "AB\nCD", 10, 5)
    lines = out.split('\n').map { |l| Gum::Ansi.strip(l) }
    lines[1].should eq("row2AB---")
    lines[2].should eq("row3CD---")
    lines[0].should eq("row1-----")
  end

  it "cuts a box taller than the screen" do
    out = Gum::Commands::Pager.overlay("a\nb", "1\n2\n3\n4", 4, 2)
    out.split('\n').size.should eq(2)
  end
end
