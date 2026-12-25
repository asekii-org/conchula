require "file_utils"
require "./spec_helper"

private alias Interpreter = Conchula::Commands::Shell::Interpreter

# Runs *line* to its end; returns its output and exit status.
private def run(interpreter : Interpreter, id : Int32, line : String) : {String, Int32}
  argv = interpreter.argv(id, line)
  output = IO::Memory.new
  status = Process.run(argv.first, argv[1..], env: interpreter.vars, clear_env: true, chdir: interpreter.dir,
    output: output, error: output)
  interpreter.finish(id)
  {output.to_s, status.exit_code}
end

# Yields an interpreter of *program* whose home directory holds *files*, and that directory.
private def with_shell(program : String, files : Hash(String, String) = {} of String => String, & : Interpreter, String ->) : Nil
  home = File.realpath(Dir.tempdir) + "/conchula-spec-#{Random::Secure.hex(6)}"
  Dir.mkdir_p(File.join(home, "sub dir"))
  files.each do |name, text|
    path = File.join(home, name)
    Dir.mkdir_p(File.dirname(path))
    File.write(path, text)
  end
  vars = {"HOME" => home, "PATH" => ENV["PATH"], "TERM" => "dumb", "XDG_CONFIG_HOME" => "#{home}/.config",
          "XDG_DATA_HOME" => "#{home}/.local/share"}
  interpreter = Interpreter.new(program, home, vars)
  begin
    yield interpreter, home
  ensure
    interpreter.close
    FileUtils.rm_rf(home)
  end
end

private POSIX_RC = "alias hey='echo alias-ran'\ngreet() { echo \"hello $1\"; }\nexport FROM_RC=yes\n"
private FISH_RC  = "alias hey 'echo alias-ran'\nfunction greet; echo \"hello $argv[1]\"; end\nset -gx FROM_RC yes\n"

private SHELLS = {
  "bash" => {".bashrc" => POSIX_RC},
  "zsh"  => {".zshrc" => POSIX_RC},
  "fish" => {".config/fish/config.fish" => FISH_RC},
}

describe Interpreter do
  SHELLS.each do |name, files|
    next unless program = Process.find_executable(name)

    describe name do
      it "knows what the startup files define" do
        with_shell(program, files) do |shell, _|
          shell.load
          run(shell, 1, "hey").should eq({"alias-ran\n", 0})
          run(shell, 2, "greet you").should eq({"hello you\n", 0})
          run(shell, 3, "echo $FROM_RC").should eq({"yes\n", 0})
          shell.words.should contain("greet")
          shell.words.should contain("hey")
        end
      end

      it "carries functions, variables and the directory to the next line" do
        with_shell(program) do |shell, home|
          define = name == "fish" ? "function later; echo kept; end; set -gx A 'b  c'" : "later() { echo kept; }; export A='b  c'"
          run(shell, 1, define).last.should eq(0)
          run(shell, 2, "later").should eq({"kept\n", 0})
          run(shell, 3, "echo \"$A\"").should eq({"b  c\n", 0})
          run(shell, 4, "cd 'sub dir' && true").last.should eq(0)
          shell.dir.should eq("#{home}/sub dir")
          run(shell, 5, "pwd").should eq({"#{home}/sub dir\n", 0})
          run(shell, 6, "cd -").last.should eq(0)
          shell.dir.should eq(home)
        end
      end
    end
  end

  {"sh", "bash", "zsh", "fish"}.each do |name|
    next unless program = Process.find_executable(name)

    it "keeps the exit status and what a line set before it exited in #{name}" do
      with_shell(program) do |shell, home|
        run(shell, 1, "cd 'sub dir'; exit 3").last.should eq(3)
        shell.dir.should eq("#{home}/sub dir")
        run(shell, 2, "false").last.should eq(1)
      end
    end

    it "keeps the state before a line that replaced #{name}" do
      with_shell(program) do |shell, home|
        run(shell, 1, "cd 'sub dir'")
        run(shell, 2, "cd /; exec true").last.should eq(0)
        run(shell, 3, "true").last.should eq(0)
        {"#{home}/sub dir", "/"}.should contain(shell.dir)
      end
    end

    it "goes to the nearest directory left when its own is gone in #{name}" do
      with_shell(program) do |shell, home|
        run(shell, 1, "cd 'sub dir' && rmdir '#{home}/sub dir'")
        shell.dir.should eq(home)
      end
    end
  end

  it "keeps what a newer line left when an older one ends after it" do
    with_shell("/bin/sh") do |shell, home|
      older = shell.argv(1, "A=old; export A")
      Process.run(older.first, older[1..], env: shell.vars, clear_env: true, chdir: shell.dir).success?.should be_true
      run(shell, 2, "cd 'sub dir'; export A=new")
      shell.finish(1)
      shell.dir.should eq("#{home}/sub dir")
      run(shell, 3, "echo $A").should eq({"new\n", 0})
    end
  end

  it "tells once that startup files did not finish, and still runs lines" do
    pending!("needs bash") unless program = Process.find_executable("bash")
    with_shell(program, {".bashrc" => "exec true\n"}) do |shell, _|
      shell.load
      run(shell, 1, "echo ran").should eq({"ran\n", 0})
      shell.take_notice.should_not be_nil
      shell.take_notice.should be_nil
    end
  end

  it "has nothing to tell when startup files finished" do
    pending!("needs bash") unless program = Process.find_executable("bash")
    with_shell(program, {".bashrc" => POSIX_RC}) do |shell, _|
      shell.load
      run(shell, 1, "hey")
      shell.take_notice.should be_nil
    end
  end

  it "keeps its state private and deletes it when closed" do
    with_shell("/bin/sh") do |shell, _|
      argv = shell.argv(1, "true")
      home = argv.find! { |arg| File.basename(arg).starts_with?("conchula-shell-") }
      (File.info(home).permissions.value.to_i & 0o777).should eq(0o700)
      shell.close
      Dir.exists?(home).should be_false
    end
  end

  it "keeps the pane of the context it stands in for" do
    shell = Interpreter.new("/opt/oddsh", "/", {} of String => String)
    outer = Conchula::Context.new(STDIN, STDOUT, STDERR)
    outer.pane = "menu"
    shell.context(outer).pane.should eq("menu")
    shell.close
  end

  it "runs lines in a shell it does not know" do
    shell = Interpreter.new("/opt/oddsh", "/", {} of String => String)
    shell.argv(1, "echo x").should eq(["/opt/oddsh", "-c", "echo x"])
    shell.close
  end
end
