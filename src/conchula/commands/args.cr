module Conchula::Commands
  # `conchula args`: parses a script's arguments and prints them as shell variables.
  module Args
    enum Shell
      Bash
      Zsh
      Fish

      # Returns *text* as one quoted word.
      def quote(text : String) : String
        fish? ? "'#{text.gsub('\\', "\\\\").gsub('\'', "\\'")}'" : "'#{text.gsub('\'', "'\\''")}'"
      end

      # Returns the statement that sets the variable *name* to *value*.
      def assign(name : String, value : CLI::Value) : String
        case value
        in Array(String), Array(Int64)
          words = value.map { |item| quote(item.to_s) }
          fish? ? ["set -g #{name}", *words].join(' ') : "#{name}=(#{words.join(' ')})"
        in Time::Span
          seconds = value.total_seconds
          scalar(name, (seconds == seconds.floor ? seconds.to_i64 : seconds).to_s)
        in Bool, String, Int64
          scalar(name, value.to_s)
        end
      end

      private def scalar(name : String, value : String) : String
        fish? ? "set -g #{name} #{quote(value)}" : "#{name}=#{quote(value)}"
      end
    end

    # A fault in the declaration, which is the script author's to fix.
    class DeclarationError < Exception
    end

    KINDS = {
      "bool"     => CLI::Kind::Bool,
      "string"   => CLI::Kind::String,
      "int"      => CLI::Kind::Int,
      "duration" => CLI::Kind::Duration,
      "strings"  => CLI::Kind::Strings,
      "ints"     => CLI::Kind::Ints,
    }

    # The command line of a script, built from its declaration.
    class Declaration
      NAME = /\A[A-Za-z][A-Za-z0-9_-]*\z/

      getter app : CLI::App

      def self.parse(text : String) : self
        declaration = nil
        text.each_line.with_index(1) do |line, number|
          line = line.strip
          next if line.empty? || line.starts_with?('#')
          begin
            values = GRAMMAR.parse(Process.parse_arguments(line), {} of String => String)
            raise DeclarationError.new("expected app, flag, arg or command") unless values.is_a?(CLI::Values)
            if values.command.name == "app"
              raise DeclarationError.new("app is declared twice") if declaration
              declaration = new(values)
            else
              (declaration || raise DeclarationError.new("the first line must declare the app")).add(values)
            end
          rescue ex : DeclarationError | CLI::ParseError | ArgumentError
            raise DeclarationError.new("line #{number}: #{ex.message}")
          end
        end
        declaration || raise DeclarationError.new("no declaration on standard input")
      end

      GRAMMAR = begin
        ignore = ->(_v : CLI::Values) { }
        app = CLI::App.new("args", "")
        app.command("app", "", &ignore)
          .arg("name", CLI::Kind::String, "")
          .arg("help", CLI::Kind::String, "", optional: true)
          .flag("version", CLI::Kind::String, "")
        app.command("flag", "", &ignore)
          .arg("name", CLI::Kind::String, "")
          .arg("help", CLI::Kind::String, "", optional: true)
          .flag("type", CLI::Kind::String, "", choices: KINDS.keys)
          .flag("short", CLI::Kind::String, "")
          .flag("default", CLI::Kind::String, "")
          .flag("choices", CLI::Kind::Strings, "")
          .flag("env", CLI::Kind::String, "")
          .flag("negatable", CLI::Kind::Bool, "")
        app.command("arg", "", &ignore)
          .arg("name", CLI::Kind::String, "")
          .arg("help", CLI::Kind::String, "", optional: true)
          .flag("type", CLI::Kind::String, "", choices: KINDS.keys)
          .flag("default", CLI::Kind::String, "")
          .flag("choices", CLI::Kind::Strings, "")
          .flag("env", CLI::Kind::String, "")
          .flag("optional", CLI::Kind::Bool, "")
        app.command("command", "", &ignore)
          .arg("name", CLI::Kind::String, "")
          .arg("help", CLI::Kind::String, "", optional: true)
        app
      end

      @root : CLI::Command
      @current : CLI::Command
      @commands = {} of String => CLI::Command
      # Every declared name with the kind it was first declared with.
      @kinds = {} of String => CLI::Kind

      def initialize(values : CLI::Values)
        version = values.string("version") if values.set?("version")
        @app = CLI::App.new(values.string("name"), values.string("help"), version)
        # -v is left to the script, where it mostly means verbose.
        @app.global_flags.map! do |flag|
          flag.name == "version" ? CLI::Flag.new("version", CLI::Kind::Bool, flag.help) : flag
        end
        @current = @root = @app.root(values.string("help"))
      end

      def add(values : CLI::Values) : Nil
        case values.command.name
        when "flag"    then add_flag(values)
        when "arg"     then add_arg(values)
        when "command" then add_command(values)
        end
      end

      # Returns the variables, without prefix, that *values* sets. Those of commands that were not chosen are empty.
      def variables(values : CLI::Values) : Hash(String, CLI::Value)
        variables = {} of String => CLI::Value
        @kinds.each { |name, kind| variables[variable(name)] = empty(kind) }
        chain(values.command) do |command|
          command.flags.each { |flag| variables[variable(flag.name)] = values[flag.name] }
          command.args.each { |arg| variables[variable(arg.name)] = values[arg.name] }
        end
        variables["command"] = values.command.path unless @commands.empty?
        variables
      end

      private def add_flag(values : CLI::Values) : Nil
        name = declare(values)
        kind = kind(values, CLI::Kind::Bool)
        short = values.string("short")
        raise DeclarationError.new("--short takes one character") if short.size > 1
        if char = short[0]?
          taken = @app.global_flags.any? { |flag| flag.short == char }
          chain(@current) { |command| taken ||= command.flags.any? { |flag| flag.short == char } }
          raise DeclarationError.new("-#{char} is already declared") if taken
        end
        raise DeclarationError.new("only bool flags are negatable") if values.bool("negatable") && !kind.bool?
        @current.flag(name, kind, help(values), default: default(values, "--#{name}", kind),
          env: values.string("env").presence || false, short: char, negatable: values.bool("negatable"),
          choices: choices(values, kind))
      end

      private def add_arg(values : CLI::Values) : Nil
        raise DeclarationError.new("a command with subcommands takes no args") unless @current.commands.empty?
        name = declare(values)
        kind = kind(values, CLI::Kind::String)
        if last = @current.args.last?
          raise DeclarationError.new("no arg can follow the list <#{last.name}>") if last.kind.slice?
        end
        default = default(values, "<#{name}>", kind)
        @current.arg(name, kind, help(values), default: default, env: values.string("env").presence || false,
          optional: values.bool("optional") || !default.nil?, choices: choices(values, kind))
      end

      private def add_command(values : CLI::Values) : Nil
        words = values.string("name").split
        raise DeclarationError.new("a command needs a name") if words.empty?
        words.each { |word| check_name(word) }
        path = words.join(' ')
        raise DeclarationError.new("command #{path} is already declared") if @commands.has_key?(path)
        name = words.pop
        parent = words.empty? ? @root : @commands[words.join(' ')]? ||
                                        raise DeclarationError.new("command #{words.join(' ')} is not declared")
        raise DeclarationError.new("a command with args takes no subcommands") unless parent.args.empty?
        @commands[path] = @current = parent.command(name, values.string("help"))
      end

      # Two commands may share a name, a command and its parents may not.
      private def declare(values : CLI::Values) : String
        name = check_name(values.string("name"))
        variable = variable(name)
        taken = variable == "command" || @app.global_flags.any? { |flag| flag.name == name }
        chain(@current) do |command|
          taken ||= command.flags.any? { |flag| variable(flag.name) == variable }
          taken ||= command.args.any? { |arg| variable(arg.name) == variable }
        end
        raise DeclarationError.new("#{name} is already taken") if taken
        @kinds[name] ||= kind(values, values.command.name == "arg" ? CLI::Kind::String : CLI::Kind::Bool)
        name
      end

      private def check_name(name : String) : String
        name.matches?(NAME) ? name : raise DeclarationError.new("#{name.inspect} is not a name")
      end

      private def kind(values : CLI::Values, fallback : CLI::Kind) : CLI::Kind
        if type = values.string("type").presence
          KINDS[type]
        elsif values.set?("negatable")
          CLI::Kind::Bool
        elsif values.set?("choices") || values.set?("default")
          CLI::Kind::String
        else
          fallback
        end
      end

      private def default(values : CLI::Values, label : String, kind : CLI::Kind) : String?
        return unless values.set?("default")
        default = values.string("default")
        CLI.convert(label, kind, default, @current)
        choices = choices(values, kind)
        if choices && kind.string? && !choices.includes?(default)
          raise DeclarationError.new("the default #{default.inspect} is not one of the choices")
        end
        default
      end

      private def choices(values : CLI::Values, kind : CLI::Kind) : Array(String)?
        return unless values.set?("choices")
        raise DeclarationError.new("only string and strings take choices") unless kind.string? || kind.strings?
        values.strings("choices")
      end

      private def help(values : CLI::Values) : String
        help = values.string("help")
        return help unless values.set?("choices")
        "#{help} (#{values.strings("choices").join(", ")})".lstrip
      end

      private def variable(name : String) : String
        name.tr("-", "_")
      end

      private def empty(kind : CLI::Kind) : CLI::Value
        case kind
        in .bool?     then false
        in .string?   then ""
        in .int?      then 0_i64
        in .duration? then Time::Span.zero
        in .strings?  then [] of String
        in .ints?     then [] of Int64
        end
      end

      private def chain(command : CLI::Command, &) : Nil
        while command
          yield command
          command = command.parent
        end
      end
    end

    def self.run(v : CLI::Values) : Nil
      shell = Shell.parse(v.string("shell"))
      prefix = v.string("prefix")
      unless prefix.matches?(/\A[A-Za-z_][A-Za-z0-9_]*\z/)
        stop(shell, 1, "conchula args: --prefix must start a variable name")
      end
      env = Conchula.context.env
      declaration = begin
        Declaration.parse(Stdin.empty? ? "" : Conchula.stdin.gets_to_end)
      rescue ex : DeclarationError
        stop(shell, 1, "conchula args: #{ex.message}")
      end
      app = declaration.app
      begin
        case parsed = app.parse(v.strings("args"), env)
        in CLI::Values
          declaration.variables(parsed).each { |name, value| Conchula.stdout.puts shell.assign("#{prefix}#{name}", value) }
        in CLI::Command then show(shell, app.help(parsed, env).join('\n'))
        in Symbol       then show(shell, parsed == :version ? app.version.to_s : app.help(nil, env).join('\n'))
        end
      rescue ex : CLI::ParseError
        help = app.help(ex.command || app.root, env).join('\n')
        stop(shell, CLI::App::EXIT_PARSE_ERROR, "#{help}\n\n#{app.name}: error: #{ex.message}")
      end
    end

    # The script prints *text* itself, so that its output can be piped.
    private def self.show(shell : Shell, text : String) : Nil
      Conchula.stdout.puts "printf '%s\\n' #{shell.quote(text)}; exit 0"
    end

    # The status of a command substitution is lost in `eval`, so the script is told to exit.
    private def self.stop(shell : Shell, status : Int32, message : String) : NoReturn
      Conchula.stderr.puts message
      Conchula.stdout.puts "exit #{status}"
      raise Exit.new(status)
    end
  end
end
