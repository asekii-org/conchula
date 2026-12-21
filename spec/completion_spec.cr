require "./spec_helper"

describe Gum::Commands::Completion do
  tree = Gum::Commands::Completion.tree(Gum.app)

  it "generates gum's bash script" do
    Gum::Commands::Completion.bash_script(tree).should eq(File.read("#{FIXTURES}/completion/gum.bash"))
  end

  it "generates gum's zsh script" do
    Gum::Commands::Completion.zsh_script(tree).should eq(File.read("#{FIXTURES}/completion/gum.zsh"))
  end

  it "generates gum's fish script" do
    Gum::Commands::Completion.fish_script(tree).should eq(File.read("#{FIXTURES}/completion/gum.fish"))
  end

  %w(bash zsh fish).each do |shell|
    it "generates a #{shell} script #{shell} can read" do
      pending!("#{shell} is not installed") unless Process.find_executable(shell)
      script = case shell
               when "bash" then Gum::Commands::Completion.bash_script(tree)
               when "zsh"  then Gum::Commands::Completion.zsh_script(tree)
               else             Gum::Commands::Completion.fish_script(tree)
               end
      error = IO::Memory.new
      status = Process.run(shell, ["-n"], input: IO::Memory.new(script), error: error)
      error.to_s.should eq ""
      status.success?.should be_true
    end
  end
end

describe Gum::Commands::Man do
  it "generates gum's man page" do
    expected = File.read("#{FIXTURES}/completion/gum.1")
    page = Gum::Commands::Man.page(Gum::Commands::Completion.tree(Gum.app), Time.local(2026, 12, 21))
    page.should eq(expected)
  end
end
