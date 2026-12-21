require "./spec_helper"

private alias Shell = Gum::Commands::Shell

private def shell_model : Shell::Model
  model = Shell::Model.new(shell: "/bin/sh", prompt: "> ", prompt_style: Gum::Style.new, placeholder: "",
    command_style: Gum::Style.new, status_style: Gum::Style.new, history_path: nil, scrollback: 100,
    match_style: Gum::Style.new, match_highlight_style: Gum::Style.new)
  model.update(Gum::TUI::ResizeMsg.new(40, 10))
  model
end

private def press(model : Shell::Model, *names : String) : Nil
  names.each { |n| model.update(Gum::TUI::KeyMsg.new(Gum::TUI::Key.new(n))) }
end

private def type(model : Shell::Model, text : String) : Nil
  text.each_char { |c| model.update(Gum::TUI::KeyMsg.new(Gum::TUI::Key.new(c.to_s, c.to_s))) }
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

describe Gum::Term::Pty do
  it "counts the bytes of a character cut off at the end" do
    Gum::Term::Pty.incomplete("aé".to_slice[0, 2]).should eq(1)
    Gum::Term::Pty.incomplete("a€".to_slice[0, 3]).should eq(2)
    Gum::Term::Pty.incomplete("a€".to_slice).should eq(0)
    Gum::Term::Pty.incomplete("ab".to_slice).should eq(0)
  end
end

describe Shell::Model do
  it "exports and unsets variables" do
    model = shell_model
    type(model, "export GUM_SHELL_SPEC=yes")
    press(model, "enter")
    ENV["GUM_SHELL_SPEC"]?.should eq("yes")
    type(model, "unset GUM_SHELL_SPEC")
    press(model, "enter")
    ENV["GUM_SHELL_SPEC"]?.should be_nil
    model.scrollback.lines.should eq(["> export GUM_SHELL_SPEC=yes", "> unset GUM_SHELL_SPEC"])
  end

  it "browses the history with up and down" do
    model = shell_model
    type(model, "export A=1")
    press(model, "enter")
    type(model, "export B=2")
    press(model, "enter")
    type(model, "draft")
    press(model, "up")
    model.panes["prompt"].model.as(Shell::Prompt).field.value.should eq("export B=2")
    press(model, "up", "up", "down")
    model.panes["prompt"].model.as(Shell::Prompt).field.value.should eq("export B=2")
    press(model, "down")
    model.panes["prompt"].model.as(Shell::Prompt).field.value.should eq("draft")
  ensure
    ENV.delete("A")
    ENV.delete("B")
  end

  it "sends esc to the output and q back to the prompt" do
    model = shell_model
    press(model, "esc")
    model.panes.focused.try(&.name).should eq("output")
    cmd = model.update(Gum::TUI::KeyMsg.new(Gum::TUI::Key.new("q")))
    msg = cmd.not_nil!.call.not_nil!
    model.update(msg)
    model.panes.focused.try(&.name).should eq("prompt")
  end
end
