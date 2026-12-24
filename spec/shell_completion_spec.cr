require "file_utils"
require "./spec_helper"

private alias Shell = Conchula::Commands::Shell

private def with_files(& : String ->) : Nil
  root = File.realpath(Dir.tempdir) + "/conchula-spec-#{Random::Secure.hex(6)}"
  %w(src spec bin home/docs).each { |name| Dir.mkdir_p(File.join(root, name)) }
  ["README.md", "my file.txt", "shard.lock", "shard.yml", ".hidden", "bin/plain", "bin/tool"].each do |name|
    File.write(File.join(root, name), "")
  end
  File.chmod(File.join(root, "bin/tool"), 0o755)
  yield root
ensure
  FileUtils.rm_rf(root) if root
end

private def complete(text : String, following : Char? = nil, grammar = Shell::Grammar::POSIX) : {String, Array(String)}
  result = {"", [] of String}
  with_files do |root|
    vars = {"PATH" => "#{root}/bin", "HOME" => "#{root}/home", "NAMED" => "x", "ROOT" => root}
    completion = Shell::Completion.of(text, following, dir: root, vars: vars, words: ["greet", "__private"], grammar: grammar)
    result = {completion.insert, completion.candidates}
  end
  result
end

describe Shell::Completion do
  it "ends a sole file with a space and a directory with a slash" do
    complete("cat REA").first.should eq("DME.md ")
    complete("ls sr").first.should eq("c/")
  end

  it "fills in what all candidates share and lists them" do
    complete("cat sh").should eq({"ard.", ["shard.lock", "shard.yml"]})
    complete("ls s").should eq({"", ["shard.lock", "shard.yml", "spec/", "src/"]})
  end

  it "escapes what the shell would split or expand" do
    complete("cat my").first.should eq("\\ file.txt ")
    complete("cat my\\ f").first.should eq("ile.txt ")
    complete("cat \"my").first.should eq(" file.txt\" ")
    complete("cat 'my").first.should eq(" file.txt' ")
  end

  it "adds nothing after the cursor's word that is there already" do
    complete("ls sr", '/').first.should eq("c")
    complete("cat REA", ' ').first.should eq("DME.md")
  end

  it "shows hidden files once their dot is typed" do
    complete("cat ").last.should_not contain(".hidden")
    complete("cat .h").first.should eq("idden ")
  end

  it "completes only directories for cd" do
    complete("cd ").last.should eq(["bin/", "home/", "spec/", "src/"])
  end

  it "completes commands where one is due" do
    complete("to").first.should eq("ol ")
    complete("gre").first.should eq("et ")
    complete("true && to").first.should eq("ol ")
    complete("sudo to").first.should eq("ol ")
    complete("A=1 to").first.should eq("ol ")
    complete("echo $(to").first.should eq("ol ")
    complete("echo to").last.should be_empty
  end

  it "completes only programs and directories for a path to a command" do
    complete("./bin/").should eq({"tool ", ["tool"]})
  end

  it "completes variables and paths under them" do
    complete("echo $NAM").first.should eq("ED")
    complete("echo ${NAM").first.should eq("ED}")
    complete("ls $ROO").first.should eq("T/")
    complete("cat $ROOT/REA").first.should eq("DME.md ")
  end

  it "completes under the home directory" do
    complete("ls ~").first.should eq("/")
    complete("ls ~/d").first.should eq("ocs/")
  end

  it "completes redirections and option values" do
    complete("tool >REA").first.should eq("DME.md ")
    complete("tool --file=REA").first.should eq("DME.md ")
  end

  it "offers nothing in a comment or for a name that does not fit" do
    complete("tool # REA").should eq({"", [] of String})
    complete("cat nope").should eq({"", [] of String})
  end
end
