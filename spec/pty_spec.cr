require "./spec_helper"

private def output(pty : Conchula::Term::Pty) : String
  String.build do |io|
    while text = pty.read_text
      io << text
    end
  end
end

describe Conchula::Term::Pty do
  it "reads what a program writes to the terminal after closing its standard streams" do
    pty = Conchula::Term::Pty.new(80, 24)
    pty.spawn(["/bin/sh", "-c", "echo first; exec <&- >&- 2>&-; sleep 0.2; echo late >/dev/tty"])
    output(pty).should eq("first\r\nlate\r\n")
  ensure
    pty.try &.close
  end

  it "tells everyone who waits how the program ended" do
    pty = Conchula::Term::Pty.new(80, 24)
    pty.spawn(["/bin/sh", "-c", "exit 3"])
    statuses = Channel(Process::Status).new
    2.times { spawn { statuses.send(pty.wait) } }
    output(pty)
    2.times { statuses.receive.exit_code.should eq(3) }
    pty.wait.exit_code.should eq(3)
  ensure
    pty.try &.close
  end
end
