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
end

describe Gum::Commands::Man do
  it "generates gum's man page" do
    expected = File.read("#{FIXTURES}/completion/gum.1")
    page = Gum::Commands::Man.page(Gum::Commands::Completion.tree(Gum.app), Time.local(2026, 12, 21))
    page.should eq(expected)
  end
end
