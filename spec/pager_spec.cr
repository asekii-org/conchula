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
