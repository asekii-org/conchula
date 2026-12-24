require "./spec_helper"

private def spin_model(title = "Working", *, align = "left", tty = true) : Conchula::Commands::Spin::Model
  spinner = Conchula::Widgets::Spinner.new(Conchula::Widgets::Spinner::KINDS["dot"])
  Conchula::Commands::Spin::Model.new(spinner, Conchula::Commands::Spin::Run.new, %w(true), title: title, align: align,
    show_stdout: false, show_stderr: false, tty: tty, out_tty: true, padding: Drive::NO_PADDING)
end

# Runs *argv*. Capturing needs a terminal on both outputs.
private def execute(*argv : String, capture = true) : Conchula::Commands::Spin::Run
  terminal = Conchula::Term::Pty.new(80, 24)
  context = Conchula::Context.new(STDIN, terminal.slave, terminal.slave)
  run = Conchula::Commands::Spin::Run.new
  Conchula.with_context(context) { Conchula::Commands::Spin.execute(argv.to_a, run, capture) }
  run
ensure
  terminal.try &.close
end

describe Conchula::Commands::Spin do
  it "captures both outputs and the exit status" do
    run = execute("sh", "-c", "echo out; echo err >&2; exit 3")
    run.stdout.to_s.lines.should eq %w(out)
    run.stderr.to_s.lines.should eq %w(err)
    run.both.to_s.lines.sort.should eq %w(err out)
    run.status.should eq 3
  end

  it "puts the spinner on the asked side of the title" do
    Drive.lines(spin_model(align: "left")).first.should end_with "Working"
    Drive.lines(spin_model(align: "right")).first.should start_with "Working"
  end

  it "shows only the title without a terminal" do
    Drive.lines(spin_model("待機中", tty: false)).should eq ["待機中"]
  end

  it "ends with an empty view when the command finishes" do
    model = spin_model
    model.update(Conchula::Commands::Spin::FinishMsg.new).should eq Conchula::TUI::QUIT
    model.view.should be_empty
  end

  it "interrupts with ctrl+c" do
    Drive.press(spin_model, "ctrl+c").should eq Conchula::TUI::INTERRUPT
  end

  it "raises when the command does not exist, captured or not" do
    {true, false}.each do |capture|
      expect_raises(IO::Error) { execute("conchula-no-such-command", capture: capture) }
    end
  end
end
