require "./spec_helper"

describe Conchula::Commands::NewLine do
  it "names shift+enter, or ctrl+j where the terminal does not report it" do
    {
      {"TERM" => "xterm-kitty"} => "shift+enter",
      {"TERM" => "xterm-256color", "TMUX" => ""} => "shift+enter",
      {"TERM" => "xterm-256color", "TMUX" => "/tmp/x,1"} => "ctrl+j",
      {"TERM" => "tmux-256color"} => "ctrl+j",
      {"TERM" => "screen"} => "ctrl+j",
      {"TERM" => "linux"} => "ctrl+j",
      {} of String => String => "ctrl+j",
    }.each do |env, key|
      binding = Conchula::Commands::NewLine.binding(env)
      binding.help_key.should eq key
      binding.keys.should eq %w(shift+enter alt+enter ctrl+j)
    end
  end
end
