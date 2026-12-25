require "./spec_helper"

describe Conchula::Commands::Completion do
  tree = Conchula::Commands::Completion.tree(Conchula.app)

  it "generates conchula's bash script" do
    Conchula::Commands::Completion.bash_script(tree).should eq(File.read("#{FIXTURES}/completion/conchula.bash"))
  end

  it "generates conchula's zsh script" do
    Conchula::Commands::Completion.zsh_script(tree).should eq(File.read("#{FIXTURES}/completion/conchula.zsh"))
  end

  it "generates conchula's fish script" do
    Conchula::Commands::Completion.fish_script(tree).should eq(File.read("#{FIXTURES}/completion/conchula.fish"))
  end

  %w(bash zsh fish).each do |shell|
    it "generates a #{shell} script #{shell} can read" do
      pending!("#{shell} is not installed") unless Process.find_executable(shell)
      script = case shell
               when "bash" then Conchula::Commands::Completion.bash_script(tree)
               when "zsh"  then Conchula::Commands::Completion.zsh_script(tree)
               else             Conchula::Commands::Completion.fish_script(tree)
               end
      error = IO::Memory.new
      status = Process.run(shell, ["-n"], input: IO::Memory.new(script), error: error)
      error.to_s.should eq ""
      status.success?.should be_true
    end
  end

  it "offers nested commands in fish after their parent only" do
    pending!("fish is not installed") unless Process.find_executable("fish")
    script = Conchula::Commands::Completion.fish_script(tree)
    offered = ->(line : String) do
      output = IO::Memory.new
      Process.run("fish", ["--no-config", "-c", "source; complete -C #{Process.quote(line)}"],
        input: IO::Memory.new(script), output: output)
      output.to_s.lines.map(&.split('\t').first)
    end

    offered.call("conchula session ").sort.should eq %w(emit events run start stop)
    offered.call("conchula ").should contain("session")
    offered.call("conchula ").should_not contain("emit")
    offered.call("conchula session emit ").should_not contain("run")
    offered.call("conchula session events --").should contain("--count")
  end
end

describe Conchula::Commands::Man do
  it "generates conchula's man page" do
    expected = File.read("#{FIXTURES}/completion/conchula.1")
    page = Conchula::Commands::Man.page(Conchula::Commands::Completion.tree(Conchula.app), Time.local(2026, 12, 21))
    page.should eq(expected)
  end
end
