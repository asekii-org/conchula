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
end

describe Conchula::Commands::Man do
  it "generates conchula's man page" do
    expected = File.read("#{FIXTURES}/completion/conchula.1")
    page = Conchula::Commands::Man.page(Conchula::Commands::Completion.tree(Conchula.app), Time.local(2026, 12, 21))
    page.should eq(expected)
  end
end
