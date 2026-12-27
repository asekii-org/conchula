require "file_utils"
require "./spec_helper"

private alias Shell = Conchula::Commands::Shell

private MODELS = [] of Shell::Model

Spec.after_each do
  MODELS.each(&.close)
  MODELS.clear
end

private def shell_model(fold : Shell::FoldPolicy = Shell::FoldPolicy::Auto, history_path : String? = nil,
                        border : Conchula::Border = Conchula::Border::NONE) : Shell::Model
  model = Shell::Model.new(shell: "/bin/sh", prompt: "> ", prompt_style: Conchula::Style.new, placeholder: "",
    command_style: Conchula::Style.new, status_style: Conchula::Style.new, history_path: history_path, scrollback: 100,
    match_style: Conchula::Style.new, match_highlight_style: Conchula::Style.new, block_height: 3, fold: fold, border: border)
  model.update(Conchula::TUI::ResizeMsg.new(60, 20))
  MODELS << model
  model
end

private def ctrl(model : Shell::Model, letter : String) : Nil
  model.update(Conchula::TUI::KeyMsg.new(Conchula::TUI::Key.new(letter, ctrl: true)))
end

private def mode(path : String) : Int32
  File.info(path).permissions.value.to_i & 0o777
end

private def type(model : Shell::Model, text : String) : Nil
  text.each_char { |c| model.update(Conchula::TUI::KeyMsg.new(Conchula::TUI::Key.new(c.to_s, c.to_s))) }
end

private def launch(channel : Channel(Conchula::TUI::Msg), cmd : Conchula::TUI::Cmd?) : Nil
  return unless cmd
  spawn do
    if msg = cmd.call
      if msg.is_a?(Conchula::TUI::BatchMsg)
        msg.cmds.each { |c| launch(channel, c) }
      else
        channel.send(msg)
      end
    end
  end
end

# Runs *line* at the prompt and feeds the model the messages its commands send until the command ends.
private def run_line(model : Shell::Model, line : String) : Nil
  model.area.value = line
  channel = Channel(Conchula::TUI::Msg).new(64)
  launch(channel, Drive.press(model, "enter"))
  deadline = Time.instant + 5.seconds
  while model.job
    select
    when msg = channel.receive
      launch(channel, model.update(msg))
    when timeout(deadline - Time.instant)
      fail "#{line} did not end"
    end
  end
end

private def content(model : Shell::Model) : Array(String)
  model.output.view.lines.map { |l| Conchula::Ansi.strip(l).rstrip }
end

describe Shell::Scrollback do
  it "keeps colours and drops other controls" do
    s = Shell::Scrollback.new
    s << "\e[31mred\e[0m \e[2K\e]0;title\a\e[?25lplain\n"
    s.lines.should eq(["\e[31mred\e[0m plain"])
  end

  it "starts a line over at a carriage return but not before a line feed" do
    s = Shell::Scrollback.new
    s << "10%\r50%" << "\r100%\r\n" << "done\r"
    s << "\n"
    s.lines.should eq(["100%", "done"])
  end

  it "waits for the rest of a control sequence split across chunks" do
    s = Shell::Scrollback.new
    s << "a\e[3"
    s << "1mb\n"
    s.lines.should eq(["a\e[31mb"])
  end

  it "erases with backspace and keeps the last lines" do
    s = Shell::Scrollback.new(2)
    s << "ab\bc\n2\n3\n"
    s.lines.should eq(["2", "3"])
    s.line("note")
    s.text.should eq("3\nnote")
  end
end

describe Conchula::Term::Pty do
  it "counts the bytes of a character cut off at the end" do
    Conchula::Term::Pty.incomplete("aé".to_slice[0, 2]).should eq(1)
    Conchula::Term::Pty.incomplete("a€".to_slice[0, 3]).should eq(2)
    Conchula::Term::Pty.incomplete("a€".to_slice).should eq(0)
    Conchula::Term::Pty.incomplete("ab".to_slice).should eq(0)
  end
end

describe "Conchula::Commands::Shell.incomplete?" do
  it "reads finished commands as complete" do
    ["echo done", "if true; then echo; fi", "for i in 1 2; do echo $i; done", "echo 'a b'", "a | b",
     "echo # (", "f() { echo; }", "for i in 1 2\ndo echo $i\ndone", "while true; do :; done", "cat <<EOF\nx\nEOF", "echo \"fi\"", "echo if", "|", "| b"].each do |text|
      Shell.incomplete?(text).should be_false, text
    end
  end

  it "reads unfinished commands as going on" do
    ["echo \\", "echo 'a", "echo \"a", "a |", "a &&", "a ||", "(a", "if true; then", "case x in",
     "while true; do", "for i in 1 2", "until false", "f() {", "cat <<EOF\nx", "cat <<-'END'\n\tx"].each do |text|
      Shell.incomplete?(text).should be_true, text
    end
  end

  it "ends a heredoc at its line only" do
    Shell.incomplete?("cat <<-END\n\tEND").should be_false
    Shell.incomplete?("cat <<END\n\tEND").should be_true
  end

  it "reads fish by its own keywords" do
    ["for i in 1 2; echo $i; end", "if true; echo; else if false; echo; end", "echo 'it\\'s'", "echo end"].each do |text|
      Shell.incomplete?(text, Shell::Grammar::FISH).should be_false, text
    end
    ["for i in 1 2", "if true", "function f", "begin", "a |", "echo 'it\\'"].each do |text|
      Shell.incomplete?(text, Shell::Grammar::FISH).should be_true, text
    end
  end
end

describe "Conchula::Commands::Shell history entries" do
  it "keeps lines of an entry together" do
    lines = [Shell.history_entry("ls"), Shell.history_entry("if a\nthen b\nfi")].join('\n').split('\n')
    Shell.history_entries(lines).should eq(["ls", "if a\nthen b\nfi"])
  end
end

describe "Conchula::Commands::Shell.duration" do
  it "shows milliseconds, seconds or minutes" do
    Shell.duration(12.milliseconds).should eq("12ms")
    Shell.duration(1500.milliseconds).should eq("1.5s")
    Shell.duration(65.seconds).should eq("1m05s")
  end
end

describe Shell::Model do
  it "answers desktop drags while the prompt has the focus" do
    model = shell_model
    model.at_prompt?.should be_true
    channel = Channel(Conchula::TUI::Msg).new(8)
    # A drop outside every pane still has to be finished.
    launch(channel, model.update(Conchula::TUI::DragMsg.new(:dropped, 200, 200, ["text/plain"])))
    select
    when msg = channel.receive
      msg.should be_a(Conchula::TUI::DragDrop::Request)
    when timeout(2.seconds)
      fail "the drop was not answered"
    end
  end

  it "exports and unsets variables for its commands, each in a block" do
    model = shell_model(Shell::FoldPolicy::None)
    run_line(model, "export CONCHULA_SHELL_SPEC=yes")
    run_line(model, "echo spec=$CONCHULA_SHELL_SPEC")
    ENV["CONCHULA_SHELL_SPEC"]?.should be_nil
    run_line(model, "unset CONCHULA_SHELL_SPEC")
    run_line(model, "echo spec=$CONCHULA_SHELL_SPEC.")
    model.blocks.map(&.command).should eq(["export CONCHULA_SHELL_SPEC=yes", "echo spec=$CONCHULA_SHELL_SPEC",
                                           "unset CONCHULA_SHELL_SPEC", "echo spec=$CONCHULA_SHELL_SPEC."])
    model.blocks.none?(&.failed?).should be_true
    content(model).should contain("spec=yes")
    content(model).should contain("spec=.")
  end

  it "changes its commands' directory with cd, leaving the process's" do
    model = shell_model(Shell::FoldPolicy::None)
    here = Dir.current
    run_line(model, "cd /")
    run_line(model, "pwd")
    run_line(model, "cd /no/such/dir")
    Dir.current.should eq(here)
    content(model).should contain("/")
    model.blocks.last.failed?.should be_true
    content(model).join('\n').should match(/cd: .*\/no\/such\/dir/)
  end

  it "deletes a word with ctrl+w and wraps with alt+shift+w" do
    model = shell_model
    type(model, "echo one two")
    Drive.press(model, "ctrl+w")
    model.area.value.should eq("echo one ")
    wrapped = model.area.soft_wrap?
    Drive.press(model, "alt+shift+w")
    model.area.soft_wrap?.should eq(!wrapped)
  end

  it "names the new line key once the prompt holds text" do
    model = shell_model
    model.@prompt.hint.should_not contain "new line"
    type(model, "a")
    model.@prompt.hint.should contain "#{model.area.insert_newline.help_key} new line"
  end

  it "adds a line with shift+enter" do
    model = shell_model
    type(model, "a")
    Drive.press(model, "shift+enter")
    type(model, "b")
    model.area.value.should eq("a\nb")
  end

  it "browses the history with up and down" do
    model = shell_model
    run_line(model, "export A=1")
    run_line(model, "export B=2")
    type(model, "draft")
    Drive.press(model, "up")
    model.area.value.should eq("export B=2")
    Drive.press(model, "up", "up", "down")
    model.area.value.should eq("export B=2")
    Drive.press(model, "down")
    model.area.value.should eq("draft")
  ensure
    ENV.delete("A")
    ENV.delete("B")
  end

  it "undoes browsing the history" do
    model = shell_model
    run_line(model, "true")
    type(model, "draft")
    Drive.press(model, "up")
    ctrl(model, "z")
    model.area.value.should eq("draft")
  end

  it "keeps the undo steps of a draft browsed away from and back to" do
    model = shell_model
    run_line(model, "true")
    type(model, "draft")
    Drive.press(model, "up", "down")
    3.times { ctrl(model, "z") }
    model.area.value.should_not eq("draft")
  end

  it "browses from the newest entry again after an undo" do
    model = shell_model
    run_line(model, "echo old")
    run_line(model, "echo new")
    type(model, "draft")
    Drive.press(model, "up")
    ctrl(model, "z")
    type(model, "ed")
    Drive.press(model, "up")
    model.area.value.should eq("echo new")
    Drive.press(model, "down")
    model.area.value.should eq("drafted")
  end

  it "undoes a history search, taken or left with esc" do
    model = shell_model
    run_line(model, "echo found")
    type(model, "echo")
    ctrl(model, "r")
    model.area.value.should eq("echo found")
    ctrl(model, "z")
    model.area.value.should eq("echo")
    ctrl(model, "r")
    Drive.press(model, "esc")
    model.area.value.should eq("echo")
    ctrl(model, "z")
    model.area.value.should eq("echo found")
  end

  it "undoes recalling a command over a draft" do
    model = shell_model
    run_line(model, "echo y")
    type(model, "draft")
    Drive.press(model, "esc", "R")
    model.area.value.should eq("echo y")
    ctrl(model, "z")
    model.area.value.should eq("draft")
  end

  it "undoes completing a / command" do
    model = shell_model
    Drive.press(model, "/")
    type(model, "wr")
    Drive.press(model, "tab")
    model.area.value.should_not eq("wr")
    ctrl(model, "z")
    model.area.value.should eq("wr")
  end

  it "keeps the history file from other users" do
    dir = File.tempname("conchula-spec")
    path = File.join(dir, "history")
    run_line(shell_model(history_path: path), "true")
    mode(path).should eq(0o600)
    File.chmod(path, 0o644)
    run_line(shell_model(history_path: path), "echo z")
    mode(path).should eq(0o600)
    File.read_lines(path).size.should eq(2)
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  it "shows a command's output under its header" do
    model = shell_model
    run_line(model, "echo one; echo two")
    block = model.blocks.last
    block.lines.should eq(["one", "two"])
    block.failed?.should be_false
    lines = content(model)
    lines.any? { |l| l.starts_with?("✓ > echo one; echo two") }.should be_true
    lines.should contain("one")
  end

  it "shows a failed command whole with its exit code" do
    model = shell_model
    run_line(model, "seq 1 8; exit 3")
    block = model.blocks.last
    block.failed?.should be_true
    block.note.should eq("exit 3")
    block.fold.should eq(Shell::Fold::Full)
    content(model).should contain("8")
  end

  it "boxes long output and folds a block with o" do
    model = shell_model
    run_line(model, "seq 1 8")
    model.blocks.last.fold.should eq(Shell::Fold::Box)
    content(model).should_not contain("1")
    Drive.press(model, "esc")
    model.panes.focused.try(&.name).should eq("output")
    Drive.press(model, "o")
    model.blocks.last.fold.should eq(Shell::Fold::Full)
    content(model).should contain("8")
    Drive.press(model, "o")
    model.blocks.last.fold.should eq(Shell::Fold::Header)
    content(model).any?(&.includes?("▸ 8 lines")).should be_true
  end

  it "selects a command's output with alt+i o" do
    model = shell_model(Shell::FoldPolicy::None)
    run_line(model, "printf 'a\\nb\\n'")
    Drive.press(model, "esc", "alt+i", "o")
    model.output.copied.should eq("a\nb")
  end

  it "recalls a command with R and drops it with d" do
    model = shell_model
    run_line(model, "echo x")
    Drive.press(model, "esc", "d", "i")
    model.blocks.should be_empty
    run_line(model, "echo y")
    Drive.press(model, "esc", "R")
    model.at_prompt?.should be_true
    model.area.value.should eq("echo y")
  end

  it "goes on to a new line when the command is unfinished" do
    model = shell_model
    model.area.value = "if true; then"
    Drive.press(model, "enter")
    model.area.value.should eq("if true; then\n")
    model.blocks.should be_empty
  end

  it "quits with q in the output" do
    model = shell_model
    Drive.press(model, "esc")
    cmd = Drive.press(model, "q").not_nil!
    msg = cmd.call.not_nil!
    quit = model.update(msg).not_nil!
    quit.call.should be_a(Conchula::TUI::QuitMsg)
  end
end

describe "Conchula::Commands::Shell::Model folds" do
  it "keeps a box that shows its last lines through later layouts" do
    model = shell_model
    run_line(model, "seq 1 30")
    run_line(model, "ls /nope")
    Drive.press(model, "pgup", "esc", "ctrl+p", "ctrl+p", "o", "o", "o")
    model.blocks.first.fold.should eq(Shell::Fold::Box)
    content(model).should contain("30")
  end
end

describe "Conchula::Commands::Shell::Model r" do
  it "runs a command again with its output" do
    model = shell_model
    run_line(model, "echo again")
    Drive.press(model, "esc")
    channel = Channel(Conchula::TUI::Msg).new(64)
    launch(channel, Drive.press(model, "r"))
    deadline = Time.instant + 5.seconds
    while model.blocks.size < 2 || model.job
      select
      when msg = channel.receive
        launch(channel, model.update(msg))
      when timeout(deadline - Time.instant)
        fail "r did not end"
      end
    end
    model.blocks.last.lines.should eq(["again"])
    model.blocks.last.running?.should be_false
  end
end

describe "Conchula::Commands::Shell::Model prompt" do
  it "follows the output in the scrollback without a separate input pane" do
    model = shell_model
    model.panes.leaves.map(&.name).should eq(["output"])
    run_line(model, "echo before")
    type(model, "echo next")
    lines = content(model)
    before = lines.index! { |line| line.includes?("before") }
    prompt = lines.index! { |line| line.includes?("> echo next") }
    prompt.should be > before
    model.at_prompt?.should be_true
    Drive.press(model, "esc")
    model.at_prompt?.should be_false
  end

  it "keeps the prompt visible after long output and when returning from output" do
    model = shell_model(Shell::FoldPolicy::None)
    model.update(Conchula::TUI::ResizeMsg.new(40, 10))
    run_line(model, "seq 1 30")
    content(model).should contain(">")
    Drive.press(model, "esc", "pgup", "pgup", "i")
    model.at_prompt?.should be_true
    content(model).should contain(">")
  end

  it "keeps output selections through unchanged prompt redraws" do
    model = shell_model
    run_line(model, "echo selected")
    Drive.press(model, "esc", "%")
    before = model.output.selected
    model.update(Shell::TickMsg.new(-1))
    model.output.selected.should eq(before)
  end

  it "pastes and clicks directly into the inline prompt" do
    model = shell_model
    model.update(Conchula::TUI::PasteMsg.new("abc"))
    model.area.value.should eq("abc")
    Drive.click(model, 2, 0)
    type(model, "x")
    model.area.value.should eq("xabc")
  end

  it "grows with its lines and keeps the first in view" do
    model = shell_model
    model.area.value = "for i in 1 2"
    Drive.press(model, "enter")
    type(model, "do echo $i")
    Drive.press(model, "enter")
    view = model.view.lines.map { |l| Conchula::Ansi.strip(l).rstrip }
    view.should contain("> for i in 1 2")
    view.should contain("> do echo $i")
  end
end

describe "Conchula::Commands::Shell::Model while a command runs" do
  it "keeps a selection through output and ticks" do
    model = shell_model(Shell::FoldPolicy::None)
    run_line(model, "echo first")
    model.area.value = "sleep 2"
    channel = Channel(Conchula::TUI::Msg).new(64)
    launch(channel, Drive.press(model, "enter"))
    Drive.press(model, "esc", "ctrl+p", "alt+a", "o")
    before = model.output.selected
    before.first.should contain("echo first")
    model.update(Shell::TickMsg.new(model.job.not_nil!.id))
    model.output.selected.should eq(before)
    model.job.not_nil!.signal(Signal::INT)
    deadline = Time.instant + 5.seconds
    while model.job
      select
      when msg = channel.receive
        launch(channel, model.update(msg))
      when timeout(deadline - Time.instant)
        fail "sleep did not end"
      end
    end
  end
end

describe "Conchula::Commands::Shell::Model / commands" do
  it "takes a command after / on an empty prompt and goes back after it" do
    model = shell_model
    run_line(model, "echo one")
    run_line(model, "echo two")
    type(model, "/")
    model.area.value.should eq("")
    model.area.prompt.should eq("/ ")
    type(model, "dr")
    Drive.press(model, "tab")
    model.area.value.should eq("drop ")
    type(model, "#{model.blocks.first.id}")
    Drive.press(model, "enter")
    model.blocks.map(&.command).should eq(["echo two"])
    model.area.prompt.should eq("> ")
  end

  it "types a / after //" do
    model = shell_model
    type(model, "//bin/true")
    model.area.value.should eq("/bin/true")
    model.area.prompt.should eq("> ")
  end

  it "leaves with esc or backspace on an empty line" do
    model = shell_model
    type(model, "/")
    Drive.press(model, "backspace")
    model.area.prompt.should eq("> ")
    type(model, "/cl")
    Drive.press(model, "esc")
    model.area.prompt.should eq("> ")
    model.area.value.should eq("")
  end

  it "folds the last command and lists the history" do
    model = shell_model
    run_line(model, "printf 'a\\nb\\nc\\nd\\ne\\n'")
    type(model, "/fold header")
    Drive.press(model, "enter")
    model.blocks.last.fold.header?.should be_true
    type(model, "/history printf")
    Drive.press(model, "enter")
    model.blocks.last.command.should eq("history printf")
    model.blocks.last.slash?.should be_true
    content(model).should contain("    1  printf 'a\\nb\\nc\\nd\\ne\\n'")
  end

  it "reports a command it does not know" do
    model = shell_model
    type(model, "/nope")
    Drive.press(model, "enter")
    model.output.view.should contain("unknown command: nope")
  end

  it "quits with /quit" do
    model = shell_model
    type(model, "/quit")
    cmd = Drive.press(model, "enter").not_nil!
    msgs = [] of Conchula::TUI::Msg
    channel = Channel(Conchula::TUI::Msg).new(8)
    launch(channel, cmd)
    3.times do
      select
      when msg = channel.receive
        msgs << msg
      when timeout(200.milliseconds)
        break
      end
    end
    msgs.any?(Conchula::TUI::QuitMsg).should be_true
  end

  it "clears a message when the next command runs" do
    model = shell_model
    type(model, "/nope")
    Drive.press(model, "enter")
    run_line(model, "echo x")
    model.output.view.should_not contain("unknown command")
  end

  it "sends a / to a running command" do
    model = shell_model
    model.area.value = "head -n 1"
    channel = Channel(Conchula::TUI::Msg).new(64)
    launch(channel, Drive.press(model, "enter"))
    type(model, "/x")
    model.area.prompt.should eq("> ")
    launch(channel, Drive.press(model, "enter"))
    deadline = Time.instant + 5.seconds
    while model.job
      select
      when msg = channel.receive
        launch(channel, model.update(msg))
      when timeout(deadline - Time.instant)
        fail "head did not end"
      end
    end
    content(model).should contain("/x")
  end

  it "routes help keys to the output after /help" do
    model = shell_model
    type(model, "/help")
    Drive.press(model, "enter")
    model.at_prompt?.should be_false
    Drive.press(model, "esc")
    Conchula::Ansi.strip(model.view).should_not contain("Blocks")
  end

  it "leaves out the pager's document views" do
    model = shell_model
    model.output.commands["raw"].should be_nil
    model.output.commands["code"].should be_nil
    model.output.commands["wrap"].should_not be_nil
  end

  it "runs exit as a shell command" do
    model = shell_model
    run_line(model, "exit 3")
    model.blocks.last.failed?.should be_true
    model.blocks.last.note.should eq("exit 3")
  end
end

describe "Conchula::Commands::Shell ! commands" do
  it "switches an empty prompt to terminal mode and back" do
    {"esc", "backspace"}.each do |key|
      model = shell_model
      type(model, "!")
      model.area.prompt.should eq("! ")
      model.area.value.should eq("")
      Conchula::Ansi.strip(model.view).should contain "runs full screen"
      Drive.press(model, key)
      model.area.prompt.should eq("> ")
    end
    model = shell_model
    type(model, "!")
    ctrl(model, "c")
    model.area.prompt.should eq("> ")
  end

  it "types a ! that is not first" do
    model = shell_model
    type(model, "echo hi!")
    model.area.prompt.should eq("> ")
    model.area.value.should eq("echo hi!")
  end

  it "runs the text of terminal mode on a terminal and returns to shell mode" do
    model = shell_model
    type(model, "!true")
    model.area.value.should eq("true")
    Drive.press(model, "enter")
    model.blocks.last.command.should eq("!true")
    model.blocks.last.terminal?.should be_true
    model.area.prompt.should eq("> ")
    model.area.value.should eq("")
  end

  it "brings a line back in the mode it was typed in" do
    model = shell_model
    model.history.concat(["echo one", "!true"])
    type(model, "draft")
    Drive.press(model, "up")
    model.area.prompt.should eq("! ")
    model.area.value.should eq("true")
    Drive.press(model, "up")
    model.area.prompt.should eq("> ")
    model.area.value.should eq("echo one")
    Drive.press(model, "down")
    Drive.press(model, "down")
    model.area.prompt.should eq("> ")
    model.area.value.should eq("draft")
  end

  it "runs on a terminal in place of the output and keeps its text in the block" do
    model = shell_model(Conchula::Commands::Shell::FoldPolicy::None)
    model.update(Conchula::TUI::ResizeMsg.new(40, 10))
    cmd = model.submit("!printf 'on a tty: '; test -t 1 && echo yes")
    queue = [cmd]
    while c = queue.shift?
      next unless c
      msg = c.call || next
      case msg
      when Conchula::TUI::BatchMsg then queue.concat(msg.cmds)
      else                              queue << model.update(msg)
      end
    end
    Conchula::Ansi.strip(model.view).should contain "on a tty: yes"
    Conchula::Ansi.strip(model.view).should contain "✓"
  end
end

describe "Conchula::Commands::Shell full-screen programs" do
  # Runs *line*, feeding the model until the block passes or five seconds went by.
  drive = ->(model : Shell::Model, line : String, keys : String?, ready : Proc(Bool)) do
    model.area.value = line
    channel = Channel(Conchula::TUI::Msg).new(64)
    launch(channel, Drive.press(model, "enter"))
    deadline = Time.instant + 5.seconds
    until ready.call
      select
      when msg = channel.receive
        launch(channel, model.update(msg))
      when timeout(deadline - Time.instant)
        fail "#{line} did not get there"
      end
    end
    if keys
      launch(channel, Drive.press(model, keys))
      while model.blocks.last.running?
        select
        when msg = channel.receive
          launch(channel, model.update(msg))
        when timeout(deadline - Time.instant)
          fail "#{line} did not end"
        end
      end
    end
  end

  it "gives the screen to a program that reads single keys" do
    model = shell_model(Shell::FoldPolicy::None)
    line = "stty -icanon -echo; printf 'press: '; head -c 1 >/dev/null; stty sane; exit 4"
    drive.call(model, line, "q", -> { model.job.nil? })
    model.blocks.last.kind.terminal?.should be_true
    model.blocks.last.note.should eq("exit 4")
  end

  it "gives the screen to a program that opens the alternate screen" do
    model = shell_model(Shell::FoldPolicy::None)
    drive.call(model, "printf '\\033[?1049hfull'; read x", "enter", -> { model.job.nil? })
    model.blocks.last.kind.terminal?.should be_true
  end

  it "switches between a full-screen program and the inline prompt" do
    model = shell_model(Shell::FoldPolicy::None)
    model.area.value = "stty -icanon -echo; head -c 1 >/dev/null; stty sane"
    channel = Channel(Conchula::TUI::Msg).new(64)
    launch(channel, Drive.press(model, "enter"))
    deadline = Time.instant + 5.seconds
    until model.panes.focused.try(&.model).is_a?(Conchula::Widgets::Terminal)
      select
      when msg = channel.receive
        launch(channel, model.update(msg))
      when timeout(deadline - Time.instant)
        fail "program did not open a terminal"
      end
    end
    Drive.click(model, 0, 0)
    model.panes.focused.try(&.model).should be_a(Conchula::Widgets::Terminal)
    model.area.value.should eq("")
    Drive.press(model, "ctrl+space", "j")
    model.at_prompt?.should be_true
    model.panes.focused.try(&.name).should eq("output")
    type(model, "draft")
    Drive.press(model, "ctrl+space", "k")
    model.panes.focused.try(&.model).should be_a(Conchula::Widgets::Terminal)
    launch(channel, Drive.press(model, "q"))
    while model.busy?
      select
      when msg = channel.receive
        launch(channel, model.update(msg))
      when timeout(deadline - Time.instant)
        fail "program did not end"
      end
    end
    model.area.value.should eq("draft")
  end

  it "leaves a program that reads lines at the prompt" do
    model = shell_model(Shell::FoldPolicy::None)
    run_line(model, "sleep 0.3; echo done")
    model.blocks.last.kind.terminal?.should be_false
    content(model).should contain("done")
  end
end

describe "Conchula::Commands::Shell::Model tab" do
  it "completes the word before the cursor" do
    model = shell_model
    type(model, "cat shard.y")
    Drive.press(model, "tab")
    model.area.value.should eq("cat shard.yml ")
  end

  it "lists the candidates when several fit" do
    model = shell_model
    type(model, "cat shard.")
    Drive.press(model, "tab")
    Conchula::Ansi.strip(model.view).should contain("shard.yml")
  end
end

private def splits(border : Conchula::Border = Conchula::Border::NONE, &) : Nil
  splits = Shell::Splits.new(shell_model(border: border))
  splits.init
  splits.update(Conchula::TUI::ResizeMsg.new(100, 30))
  begin
    yield splits
  ensure
    splits.close
  end
end

# A command that prints "there" in the folder *path*. The path itself would wrap or scroll away in a small pane.
private def in_folder(path : String) : String
  "[ \"$PWD\" = #{Process.quote(path)} ] && echo there"
end

private def prefixed(splits : Shell::Splits, name : String) : Conchula::TUI::Cmd?
  Drive.press(splits, "ctrl+space")
  Drive.press(splits, name)
end

describe Conchula::Commands::Shell::Splits do
  it "opens a shell with the state of the focused one and focuses it" do
    splits do |s|
      first = s.shell?.not_nil!
      run_line(first, "cd src; export SPLIT_SPEC=1")
      prefixed(s, "v")
      s.panes.leaves.size.should eq(2)
      second = s.shell?.not_nil!
      second.should_not be(first)
      run_line(second, "#{in_folder(File.join(Dir.current, "src"))}; echo v=$SPLIT_SPEC")
      content(second).should contain("there")
      content(second).should contain("v=1")
    end
  end

  it "keeps the state of the shells apart" do
    splits do |s|
      first = s.shell?.not_nil!
      run_line(first, "export SPLIT_SPEC=1")
      prefixed(s, "s")
      run_line(s.shell?.not_nil!, "cd src; export SPLIT_SPEC=2")
      run_line(first, "#{in_folder(Dir.current)}; echo v=$SPLIT_SPEC")
      content(first).should contain("v=1")
      content(first).should contain("there")
    end
  end

  it "moves directly between shells without a hidden input pane" do
    splits do |s|
      first = s.shell?.not_nil!
      prefixed(s, "s")
      second = s.shell?.not_nil!
      second.at_prompt?.should be_true
      prefixed(s, "k")
      s.shell?.should be(first)
      prefixed(s, "j")
      s.shell?.should be(second)
      second.at_prompt?.should be_true
    end
  end

  it "sends the pane keys to a single shell" do
    splits do |s|
      Drive.press(s, "esc")
      s.shell?.not_nil!.at_prompt?.should be_false
      prefixed(s, "k")
      s.shell?.not_nil!.at_prompt?.should be_false
      prefixed(s, "x")
      s.panes.leaves.size.should eq(1)
    end
  end

  it "closes a shell, unless a command runs" do
    splits do |s|
      first = s.shell?.not_nil!
      prefixed(s, "v")
      second = s.shell?.not_nil!
      type(second, "sleep 0.2")
      Drive.press(second, "enter")
      prefixed(s, "x")
      s.panes.leaves.size.should eq(2)
      prefixed(s, "h")
      s.shell?.should be(first)
      prefixed(s, "x")
      s.panes.leaves.size.should eq(1)
      s.shell?.should be(second)
    end
  end

  it "splits on /split" do
    splits do |s|
      type(s.shell?.not_nil!, "/split down")
      msgs = [Drive.press(s, "enter").try(&.call)].compact
      until msgs.empty?
        case msg = msgs.pop
        when Conchula::TUI::BatchMsg then msg.cmds.each { |c| c.call.try { |m| msgs << m } }
        when Conchula::TUI::PaneMsg
          next unless msg.msg.is_a?(Conchula::TUI::BatchMsg | Shell::SplitMsg)
          split = msg.msg.is_a?(Shell::SplitMsg)
          cmd = s.update(msg)
          cmd.try(&.call).try { |m| msgs << m } unless split
        end
      end
      s.panes.leaves.size.should eq(2)
    end
  end

  it "shows the pane keys while the prefix is held" do
    splits do |s|
      before = s.view
      Drive.press(s, "ctrl+space")
      hint = Conchula::Ansi.strip(s.view.split('\n').last)
      hint.should contain "split right"
      hint.should contain "esc cancel"
      hint.should_not contain "close"
      hint.should_not contain "fold"
      Drive.press(s, "esc")
      s.view.should eq before
      s.panes.leaves.size.should eq 1

      prefixed(s, "v")
      Drive.press(s, "ctrl+space")
      Conchula::Ansi.strip(s.view.split('\n').last).should contain "close"
    end
  end

  it "lets go of the prefix on a click" do
    splits do |s|
      before = s.view
      Drive.press(s, "ctrl+space")
      s.view.should_not eq before
      Drive.click(s, 5, 5)
      Drive.press(s, "v")
      s.panes.leaves.size.should eq 1
    end
  end

  it "puts framed shells against each other and keeps a line between plain ones" do
    splits(Conchula::Border::ROUNDED) do |s|
      prefixed(s, "v")
      top = Conchula::Ansi.strip(s.view).split('\n')[0]
      top.should contain "╮╭"
      top.should contain "╭──\u{e0b6}"
      top.should contain "\u{e0b4}"
      prefixed(s, "s")
      Conchula::Ansi.strip(s.view).should_not match(/││[│├╭╰]/)
    end
    splits do |s|
      prefixed(s, "v")
      Conchula::Ansi.strip(s.view).split('\n')[5].should contain "│"
    end
  end
end
