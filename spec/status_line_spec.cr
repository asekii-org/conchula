require "./spec_helper"
require "file_utils"

private alias StatusLine = Conchula::Widgets::StatusLine
private alias Segment = Conchula::Widgets::StatusLine::Segment
private alias Status = Conchula::Commands::StatusCommand

private def seg(text : String, priority : Int32 = 0, cut : StatusLine::Cut = :end) : Segment
  Segment.new(text, Conchula::Style.new, priority, cut)
end

private def repo(head : String, &) : Nil
  dir = File.tempname("conchula-status")
  Dir.mkdir_p(File.join(dir, ".git"))
  File.write(File.join(dir, ".git", "HEAD"), head)
  yield dir
ensure
  FileUtils.rm_rf(dir) if dir
end

describe Conchula::Widgets::StatusLine do
  it "sets the groups at the left, in the center and at the right" do
    line = StatusLine.new(left: [seg("a"), seg("b")], center: [seg("mid")], right: [seg("z")])
    line.view(13).should eq "a b  mid    z"
    line.view.should eq "a b mid z"
  end

  it "keeps the center off the sides" do
    StatusLine.new(left: [seg("longleft")], center: [seg("mid")], right: [seg("z")]).view(15).should eq "longleft mid  z"
    StatusLine.new(center: [seg("mid")]).view(9).should eq "   mid"
    StatusLine.new(right: [seg("z")]).view(4).should eq "   z"
  end

  it "is as short as its last text" do
    StatusLine.new(left: [seg("a"), seg("")]).view(10).should eq "a"
    StatusLine.new.view(10).should eq ""
  end

  it "drops the lowest priority first, then cuts what is left" do
    line = StatusLine.new(left: [seg("directory", 3, :start), seg("main", 1)], right: [seg("exit 1", 2), seg("5s")])
    line.view(24).should eq "directory main exit 1 5s"
    line.view(23).should eq "directory main   exit 1"
    line.view(20).should eq "directory     exit 1"
    line.view(15).should eq "directory"
    line.view(5).should eq "…tory"
    line.view(2).should eq "…y"
    line.view(0).should eq ""
  end

  it "cuts a segment to its least width before it drops others" do
    line = StatusLine.new(left: [Segment.new("a/long/directory", priority: 3, cut: :start, least: 6), seg("main", 1)],
      right: [seg("exit 1", 2)])
    line.view(28).should eq "a/long/directory main exit 1"
    line.view(20).should eq "…rectory main exit 1"
    line.view(18).should eq "…ctory main exit 1"
    line.view(17).should eq "…directory exit 1"
    line.view(4).should eq "…ory"
  end

  it "never gets wider than asked for" do
    style = Conchula::Style.new.padding(0, 1).foreground("1")
    line = StatusLine.new(left: [Segment.new("日本語", style, 1), Segment.new("b\nc", style)], center: [seg("中")],
      right: [Segment.new("zz中zz", style, 2, :start, least: 4)], fill: "─")
    (0..40).each do |width|
      text = line.view(width)
      Conchula::Ansi.width(text).should be <= width
      text.should_not contain '\n'
    end
  end

  it "fills the gaps with spaces around" do
    line = StatusLine.new(left: [seg("a")], right: [seg("z")], fill: "─")
    line.view(8).should eq "a ──── z"
    line.view(4).should eq "a  z"
  end

  it "runs the fill up to round ends and keeps a space from other text" do
    pill = ->(text : String) { Segment.new(text, pill: true) }
    line = StatusLine.new(left: [pill.call("a"), pill.call("b")], right: [seg("x"), pill.call("z")], fill: "─")
    Conchula::Ansi.strip(line.view(16)).should eq "\u{e0b6}a\u{e0b4}─\u{e0b6}b\u{e0b4}─── x \u{e0b6}z\u{e0b4}"
    line.right = [pill.call("z")]
    Conchula::Ansi.strip(line.view(12)).should eq "\u{e0b6}a\u{e0b4}─\u{e0b6}b\u{e0b4}──\u{e0b6}z\u{e0b4}"
  end
end

describe Conchula::Commands::StatusCommand do
  it "shows the exit code and the duration only when they matter" do
    Status.line("/x", nil, 0, 200.milliseconds).view.should contain "/x"
    text = Conchula::Ansi.strip(Status.line("/x", "main", 2, 3.seconds).view(40))
    text.should start_with "/x main "
    text.should contain "exit 2 3"
    Conchula::Ansi.strip(Status.line("/x", nil, 0, 200.milliseconds).view).should eq "/x"
  end

  it "takes control characters out of names" do
    text = Conchula::Ansi.strip(Status.line("/a\e]0;x\ab\n", "c\rd", 0, Time::Span.zero).view)
    text.should eq "/a?]0;x?b? c?d"
  end

  it "finds the branch from a subdirectory" do
    repo("ref: refs/heads/feat/a-b\n") do |dir|
      sub = File.join(dir, "x", "y")
      Dir.mkdir_p(sub)
      Status.branch(dir).should eq "feat/a-b"
      Status.branch(sub).should eq "feat/a-b"
    end
  end

  it "shows the commit when no branch is checked out" do
    repo("0123456789abcdef0123456789abcdef01234567\n") { |dir| Status.branch(dir).should eq "0123456" }
  end

  it "shows no branch that git keeps elsewhere" do
    repo("ref: refs/heads/.invalid\n") { |dir| Status.branch(dir).should be_nil }
  end

  it "follows the file of a worktree" do
    repo("ref: refs/heads/main\n") do |dir|
      Dir.mkdir_p(File.join(dir, ".git", "worktrees", "w"))
      File.write(File.join(dir, ".git", "worktrees", "w", "HEAD"), "ref: refs/heads/side\n")
      Dir.mkdir(File.join(dir, "w"))
      File.write(File.join(dir, "w", ".git"), "gitdir: ../.git/worktrees/w\n")
      Status.branch(File.join(dir, "w")).should eq "side"
    end
  end

  it "finds nothing outside a repository" do
    Status.branch("/").should be_nil
    Status.branch("/nowhere/at/all").should be_nil
  end

  it "marks escapes for the line editor of the shell" do
    text = "\e[1m\e[36m50%\e[0m"
    Status.escape(text, "zsh").should eq "%{\e[1m\e[36m%}50%%%{\e[0m%}"
    Status.escape(text, "bash").should eq "\u0001\e[1m\e[36m\u000250%\u0001\e[0m\u0002"
    Status.escape(text, "fish").should eq text
  end

  it "gives the directory and the branch round ends only when asked to" do
    plain = Status.line("/x", "main", 2, 3.seconds).view(60)
    plain.should_not contain "\u{e0b6}"
    round = Conchula::Ansi.strip(Status.line("/x", "main", 2, 3.seconds, pills: true).view(60))
    round.should start_with "\u{e0b6}/x\u{e0b4} \u{e0b6}main\u{e0b4} "
    round.count('\u{e0b6}').should eq 2
    round.should contain "exit 2"
  end

  it "cuts a segment inside its round ends" do
    line = StatusLine.new(left: [Segment.new("a long branch", pill: true)])
    Conchula::Ansi.strip(line.view(8)).should eq "\u{e0b6}a lon…\u{e0b4}"
    (0..20).each { |width| Conchula::Ansi.width(line.view(width)).should be <= width }
  end
end

describe Conchula::Style do
  it "fills a pill with its background, else with its foreground" do
    filled = Conchula::Style.new.foreground("0").background("212").pill("a")
    Conchula::Ansi.strip(filled).should eq "\u{e0b6}a\u{e0b4}"
    filled.should_not contain "\e[7m"
    Conchula::Ansi.strip(Conchula::Style.new.foreground("212").pill("a")).should eq "\u{e0b6}a\u{e0b4}"
  end

  it "draws no pill around nothing" do
    Conchula::Style.new.foreground("212").pill("").should eq ""
  end
end
