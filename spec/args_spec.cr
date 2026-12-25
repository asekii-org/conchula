require "./spec_helper"

private DEPLOY = <<-DECLARATION
  # A deploy script.
  app deploy "Ship a build" --version 1.2.0
  flag verbose "Say more" --short v
  flag dry-run "Change nothing"

  command push "Send a build"
  flag env "Where to" --short e --choices staging,production --default staging
  flag retries "How often" --type int --default 2
  flag tag "Labels" --type strings
  arg file "What to send"

  command remote "Manage remotes"
  command "remote add" "Add a remote"
  arg url "Its address"
  DECLARATION

private LIST = <<-DECLARATION
  app show
  flag text --type string
  arg files --type strings --optional
  DECLARATION

private record Outcome, status : Int32, output : String, errors : String

private def args(declaration : String, *argv, shell : String = "bash", options : Array(String) = [] of String) : Outcome
  input, feed = IO.pipe
  result, output = IO.pipe
  problems, errors = IO.pipe
  feed << declaration
  feed.close
  env = {"TERM" => "dumb", "NO_COLOR" => "1"}
  status = Conchula.with_context(Conchula::Context.new(input, output, errors, env)) do
    Conchula.main(["args", "--shell", shell, *options, "--", *argv])
  end
  output.close
  errors.close
  Outcome.new(status, result.gets_to_end, problems.gets_to_end)
end

private def failure(declaration : String) : String
  outcome = args(declaration)
  outcome.status.should eq(1)
  outcome.output.should eq("exit 1\n")
  outcome.errors.chomp
end

# Evaluates *code* as scripts do and then runs *script* in the real *shell*, and returns its status and output.
private def evaluate(shell : String, code : String, script : String) : {Int32, String}
  output = IO::Memory.new
  flags = {"bash" => ["--norc", "--noprofile"], "zsh" => ["-f"], "fish" => ["--no-config"]}[shell]
  evaluation = shell == "fish" ? "eval $CODE" : %(eval "$CODE")
  status = Process.run(shell, flags + ["-c", "#{evaluation}\n#{script}"], env: {"CODE" => code}, output: output, error: output)
  {status.exit_code, output.to_s}
end

describe "conchula args" do
  it "assigns every declared variable, given or not" do
    outcome = args(DEPLOY, "push", "-v", "--env", "production", "--tag", "a,b", "app.tar")
    outcome.status.should eq(0)
    outcome.errors.should be_empty
    lines = outcome.output.lines
    lines.should contain("arg_command='push'")
    lines.should contain("arg_verbose='true'")
    lines.should contain("arg_dry_run='false'")
    lines.should contain("arg_env='production'")
    lines.should contain("arg_retries='2'")
    lines.should contain("arg_tag=('a' 'b')")
    lines.should contain("arg_file='app.tar'")
    lines.should contain("arg_url=''")
  end

  it "names a nested command by its path" do
    args(DEPLOY, "remote", "add", "host").output.lines.should contain("arg_command='remote add'")
  end

  it "assigns no command when the script declares none" do
    args(LIST).output.should_not contain("arg_command")
  end

  it "takes another prefix" do
    args(LIST, "--text", "x", options: ["--prefix", "my_"]).output.lines.should contain("my_text='x'")
  end

  it "refuses a prefix that cannot start a variable name" do
    outcome = args(LIST, options: ["--prefix", "1-"])
    outcome.status.should eq(1)
    outcome.output.should eq("exit 1\n")
    outcome.errors.should eq("conchula args: --prefix must start a variable name\n")
  end

  it "keeps escape sequences in values without colors" do
    args(LIST, "--text", "\e[31mred\e[0m").output.should contain("\e[31mred\e[0m")
  end

  it "has the script exit with 80 after a parse error" do
    outcome = args(DEPLOY, "push", "--env", "moon", "app.tar")
    outcome.status.should eq(80)
    outcome.output.should eq("exit 80\n")
    outcome.errors.should contain("deploy: error: ")
    outcome.errors.should contain("moon")
  end

  it "leaves --version unknown unless it is declared" do
    args(LIST, "--version").status.should eq(80)
  end

  describe "declaration errors" do
    it "needs a declaration" do
      failure("").should eq("conchula args: no declaration on standard input")
    end

    it "counts blank lines and comments" do
      failure("\n\n# note\nflag x\n").should eq("conchula args: line 4: the first line must declare the app")
    end

    {
      "app a\napp b"                                  => "line 2: app is declared twice",
      "app a\nflag x --short xy"                      => "line 2: --short takes one character",
      "app a\nflag one --short x\nflag two --short x" => "line 3: -x is already declared",
      "app a\nflag x --type int --negatable"          => "line 2: only bool flags are negatable",
      "app a\ncommand b\ncommand b"                   => "line 3: command b is already declared",
      "app a\ncommand \"b c\""                        => "line 2: command b is not declared",
      "app a\narg x --type strings\narg y"            => "line 3: no arg can follow the list <x>",
      "app a\nflag 1x"                                => "line 2: \"1x\" is not a name",
      "app a\nflag x\nflag x"                         => "line 3: x is already taken",
      "app a\nflag x --choices a,b --default c"       => "line 2: the default \"c\" is not one of the choices",
      "app a\nflag x --type int --choices 1,2"        => "line 2: only string and strings take choices",
    }.each do |declaration, message|
      it "reports #{message}" do
        failure(declaration).should eq("conchula args: #{message}")
      end
    end
  end

  {"bash", "zsh", "fish"}.each do |shell|
    describe "in #{shell}" do
      if Process.find_executable(shell)
        it "hands over values unchanged" do
          values = {"it's", "back\\slash\\", "two\nlines", "$(echo no) `echo no` $HOME", "*", "", "-n", "\\'"}
          code = args(LIST, "--text=#{values[0]}", "--", *values, shell: shell).output
          list = shell == "fish" ? "$arg_files" : "\"${arg_files[@]}\""
          text = shell == "fish" ? "\"$arg_text\"" : "\"$arg_text\""
          status, output = evaluate(shell, code, "printf '<%s>' #{text} #{list}")
          status.should eq(0)
          output.should eq("<#{values[0]}>" + values.map { |value| "<#{value}>" }.join)
        end

        it "prints help on standard output and exits with 0" do
          outcome = args(DEPLOY, "--help", shell: shell)
          outcome.status.should eq(0)
          outcome.errors.should be_empty
          status, output = evaluate(shell, outcome.output, "echo reached")
          status.should eq(0)
          output.should contain("Ship a build")
          output.should_not contain("reached")
        end

        it "prints the declared version" do
          evaluate(shell, args(DEPLOY, "--version", shell: shell).output, "echo reached").should eq({0, "1.2.0\n"})
        end

        it "exits with 80 after a parse error" do
          evaluate(shell, args(DEPLOY, "--nope", shell: shell).output, "echo reached").should eq({80, ""})
        end
      else
        pending "needs #{shell}"
      end
    end
  end
end
