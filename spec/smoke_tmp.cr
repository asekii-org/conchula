require "../src/gum"
module Gum::Commands
  {% for n in %w(Choose Confirm FilePicker Filter Format Input Join Pager Spin StyleCommand Table Write Log VersionCheck Completion Man) %}
    module {{n.id}}; def self.run(v); end; end
  {% end %}
end
dir = ARGV[0]
app = Gum.app
fails = 0
Dir.glob("#{dir}/*.txt").sort.each do |path|
  base = File.basename(path, ".txt")
  name, _, w = base.partition('.')
  width = w.empty? ? "80" : w
  cmd = name == "root" ? nil : app[name]
  got = app.help(cmd, {"COLUMNS" => width}).join('\n') + "\n"
  want = File.read(path)
  if got != want
    fails += 1
    File.write("/home/speckman/.claude/jobs/ac07e57c/tmp/got_#{base}.txt", got)
    puts "DIFF #{base}"
  end
end
puts "fails=#{fails}"
