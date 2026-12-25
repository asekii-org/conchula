require "levenshtein"

module Conchula::CLI
  # A command-line error kong reports with usage and exit status 80.
  class ParseError < Exception
    getter command : Command?

    def initialize(message : String, @command : Command? = nil)
      super(message)
    end
  end

  # A command-line application with subcommands, parsed the way Go's kong does.
  class App
    EXIT_PARSE_ERROR = 80

    getter name : String
    getter description : String
    getter version : String?
    getter root : Command? = nil
    getter commands = [] of Command
    getter global_flags : Array(Flag)
    @prepare : Proc(Values, Nil)? = nil

    # Creates an app with a `--help` flag, and a `--version` flag unless *version* is nil.
    def initialize(@name, @description, @version = nil)
      @global_flags = [Flag.new("help", Kind::Bool, "Show context-sensitive help.", short: 'h')]
      @global_flags << Flag.new("version", Kind::Bool, "Print the version number", short: 'v') if @version
    end

    # Makes the app itself a command with arguments and flags of its own, and returns it.
    #
    # Its subcommands are added to the returned command, not to the app.
    def root(help : String) : Command
      @root = Command.new("", help)
    end

    # Runs the block with the parsed values before every command, as in setting up its context.
    def prepare(&@prepare : Values -> Nil) : Nil
    end

    # Adds a command and returns it for adding arguments and flags.
    def command(name : String, help : String, hidden : Bool = false, &action : Values -> Nil) : Command
      cmd = Command.new(name, help, hidden, &action)
      @commands << cmd
      cmd
    end

    # Adds a command that only groups subcommands and returns it.
    def group(name : String, help : String, hidden : Bool = false) : Command
      cmd = Command.new(name, help, hidden)
      @commands << cmd
      cmd
    end

    # Returns the command named *name*, or nil.
    def [](name : String) : Command?
      @commands.find { |c| c.name == name }
    end

    # Parses *argv* and runs the selected command; returns the exit status for help, version and parse errors.
    def run(argv : Array(String), stdout : IO = STDOUT, stderr : IO = STDERR, env : Hash(String, String)? = nil) : Int32?
      env ||= ENV.to_h
      result = parse(argv, env)
      case result
      in Values
        @prepare.try &.call(result)
        result.command.action.try &.call(result)
        nil
      in Symbol
        stdout.puts(result == :version ? @version : help(nil, env).join('\n'))
        0
      in Command
        stdout.puts(help(result, env).join('\n'))
        0
      end
    rescue ex : ParseError
      stdout.puts(help(ex.command, env || ENV.to_h).join('\n'))
      stdout.puts
      stderr.puts("#{@name}: error: #{ex.message}")
      EXIT_PARSE_ERROR
    end

    # Returns the help lines for *command*, or for the app when nil.
    def help(command : Command?, env : Hash(String, String) = ENV.to_h) : Array(String)
      Help.new(self, CLI.help_width(env)).render(command)
    end

    # Returns the parsed values, the command whose help was asked for, or `:help`/`:version` for the app.
    #
    # Raises `ParseError` when *argv* does not match.
    def parse(argv : Array(String), env : Hash(String, String) = ENV.to_h) : Values | Command | Symbol
      Parser.new(self, argv, env).parse
    end
  end

  # Returns the help width: `$COLUMNS`, else the width of the terminal on stdout, else 80.
  def self.help_width(env : Hash(String, String)) : Int32
    env["COLUMNS"]?.try(&.to_i?) || Term.size(Conchula.stdout.fd).try(&.[0]) || 80
  end

  private class Parser
    @command : Command? = nil
    @given = {} of String => Value
    @positionals = [] of String
    @request : Symbol? = nil
    @index = 0

    def initialize(@app : App, @argv : Array(String), @env : Hash(String, String))
      @command = @app.root
    end

    def parse : Values | Command | Symbol
      trace
      if request = @request
        return @command || request if request == :help
        return :version
      end
      command = @command || raise ParseError.new(missing_command(@app.commands))
      raise ParseError.new(missing_command(command.commands), command) unless command.commands.empty?
      values = resolve(command)
      Values.new(command, values, @given.keys.to_set)
    end

    private def flags : Array(Flag)
      (command = @command) ? @app.global_flags + command.all_flags : @app.global_flags
    end

    private def trace : Nil
      dashdash = false
      while @index < @argv.size
        token = @argv[@index]
        @index += 1
        if dashdash
          positional(token)
        elsif token == "--"
          dashdash = true
        elsif token.starts_with?("--")
          long_flag(token)
        elsif token.starts_with?('-') && token.size > 1
          short_flags(token)
        else
          positional(token)
        end
      end
    end

    private def positional(token : String) : Nil
      if (command = @command) && !command.commands.empty? && @positionals.empty?
        sub = command[token] || raise ParseError.new(
          CLI.candidates(token, command.commands.reject(&.hidden?).map(&.name), "unexpected argument #{token}"), command)
        @command = sub
      elsif command = @command
        args = command.args
        filled = filled_args(command)
        if filled >= args.size && !args.last?.try(&.cumulative?)
          raise ParseError.new("unexpected argument #{token}", command)
        end
        @positionals << token
      else
        cmd = @app[token]
        unless cmd
          names = @app.commands.reject(&.hidden?).map(&.name)
          raise ParseError.new(CLI.candidates(token, names, "unexpected argument #{token}"))
        end
        @command = cmd
      end
    end

    # Returns how many positional args the collected tokens fill; a cumulative arg takes the rest.
    private def filled_args(command : Command) : Int32
      count = 0
      remaining = @positionals.size
      command.args.each do |arg|
        break if remaining == 0
        return command.args.size if arg.cumulative?
        remaining -= 1
        count += 1
      end
      count
    end

    private def long_flag(token : String) : Nil
      name, eq, inline = token.partition('=')
      has_inline = !eq.empty?
      negated = false
      flag = flags.find { |f| f.long == name }
      unless flag
        flag = flags.find { |f| f.negated_long == name }
        negated = !flag.nil?
      end
      flag ||= raise ParseError.new(CLI.candidates(name, candidates, "unknown flag #{name}"), @command)
      if flag.bool?
        value = has_inline ? CLI.parse_bool(flag, inline, @command) : true
        store(flag, negated ? !value : value)
      else
        store(flag, convert(flag, has_inline ? inline : next_value(flag)))
      end
    end

    private def short_flags(token : String) : Nil
      chars = token[1..]
      i = 0
      while i < chars.size
        c = chars[i]
        flag = flags.find { |f| f.short == c } ||
               raise ParseError.new(CLI.candidates("-#{c}", candidates, "unknown flag -#{c}"), @command)
        if flag.bool?
          store(flag, true)
          i += 1
        else
          rest = chars[i + 1..]
          store(flag, convert(flag, rest.empty? ? next_value(flag) : rest))
          return
        end
      end
    end

    private def candidates : Array(String)
      list = [] of String
      flags.each do |f|
        list << f.long
        f.short.try { |s| list << "-#{s}" }
      end
      list
    end

    private def next_value(flag : Flag) : String
      if @index >= @argv.size
        raise ParseError.new(%(--#{flag.name}: expected #{flag.kind.type_name} value but got "EOL" (<EOL>)), @command)
      end
      token = @argv[@index]
      if token.starts_with?('-') && token != "-"
        type = token.starts_with?("--") ? "long flag" : "short flag"
        raise ParseError.new(%(--#{flag.name}: expected #{flag.kind.type_name} value but got #{token.inspect} (#{type}); perhaps try --#{flag.name}=#{token.inspect}?), @command)
      end
      @index += 1
      token
    end

    private def convert(flag : Flag, raw : String) : Value
      CLI.convert(flag.long, flag.kind, raw, @command)
    end

    private def store(flag : Flag, value : Value) : Nil
      if @app.global_flags.any?(&.same?(flag))
        @request ||= flag.name == "help" ? :help : :version
        return
      end
      prior = @given[flag.name]?
      if prior.is_a?(Array(String)) && value.is_a?(Array(String))
        @given[flag.name] = prior + value
      elsif prior.is_a?(Array(Int64)) && value.is_a?(Array(Int64))
        @given[flag.name] = prior + value
      else
        @given[flag.name] = value
      end
    end

    private def missing_command(commands : Array(Command)) : String
      names = commands.reject(&.hidden?).map { |c| c.name.inspect }
      names = names.first(5) + ["..."] if names.size > 5
      names.size == 1 ? "expected #{names[0]}" : "expected one of #{names.join(", ")}"
    end

    private def resolve(command : Command) : Hash(String, Value)
      values = {} of String => Value
      command.all_flags.each do |flag|
        given = @given.fetch(flag.name) { from_env(flag, command) }
        value = given.nil? ? default_value(flag, command) : given
        check_choices(flag.long, flag.choices, value, command) unless given.nil? && flag.default.nil?
        values[flag.name] = value
      end

      missing = [] of String
      remaining = @positionals.dup
      command.args.each do |arg|
        if arg.cumulative?
          taken = remaining.dup
          remaining.clear
          if taken.empty?
            taken = env_value(arg.env).try { |v| [v] } || arg.default.try { |d| [d] } || [] of String
          end
          missing << arg.summary if taken.empty? && arg.required?
          value = arg.kind.ints? ? taken.map { |raw| CLI.convert("<#{arg.name}>", :int, raw, command).as(Int64) } : taken
          check_choices("<#{arg.name}>", arg.choices, value, command)
          values[arg.name] = value
        else
          v = remaining.shift? || env_value(arg.env) || arg.default
          missing << arg.summary if v.nil? && arg.required?
          value = v ? CLI.convert("<#{arg.name}>", arg.kind, v, command) : zero(arg.kind)
          check_choices("<#{arg.name}>", arg.choices, value, command) if v
          values[arg.name] = value
        end
      end
      raise ParseError.new("expected #{missing.join(' ').inspect}", command) unless missing.empty?

      command.xors.each do |group|
        set = group.select { |n| @given.has_key?(n) }
        if set.size > 1
          raise ParseError.new(set.join(" and ") { |n| "--#{n}" } + " can't be used together", command)
        end
      end
      values
    end

    private def check_choices(label : String, choices : Array(String)?, value : Value, command : Command) : Nil
      return unless choices
      wrong = case value
              when String        then value unless choices.includes?(value)
              when Array(String) then value.find { |v| !choices.includes?(v) }
              end
      return unless wrong
      list = choices.join(',', &.inspect)
      raise ParseError.new("#{label} must be one of #{list} but got #{wrong.inspect}", command)
    end

    private def env_value(name : String?) : String?
      Env.fetch(@env, name) if name
    end

    private def from_env(flag : Flag, command : Command) : Value?
      raw = env_value(flag.env) || return nil
      if flag.bool?
        CLI.parse_bool(flag, raw, command)
      else
        CLI.convert(flag.long, flag.kind, raw, command)
      end
    end

    private def default_value(flag : Flag, command : Command) : Value
      if raw = flag.default
        return CLI.convert(flag.long, flag.kind, raw, command) unless flag.bool?
        return CLI.parse_bool(flag, raw, command)
      end
      zero(flag.kind)
    end

    private def zero(kind : Kind) : Value
      case kind
      in .bool?     then false
      in .string?   then ""
      in .int?      then 0_i64
      in .duration? then Time::Span.zero
      in .strings?  then [] of String
      in .ints?     then [] of Int64
      end
    end
  end

  # Returns *raw* converted to the value of a flag or argument of *kind*, which errors call *label*.
  def self.convert(label : String, kind : Kind, raw : String, command : Command? = nil) : Value
    case kind
    in .bool?
      raw == "true"
    in .string?
      raw
    in .int?
      parse_int(label, raw, command)
    in .duration?
      begin
        Duration.parse(raw)
      rescue ex : ArgumentError
        raise ParseError.new(%(#{label}: expected duration but got #{raw.inspect}: #{ex.message}), command)
      end
    in .strings?
      raw.empty? ? [] of String : raw.split(',')
    in .ints?
      raw.empty? ? [] of Int64 : raw.split(',').map { |r| parse_int(label, r, command) }
    end
  end

  private def self.parse_int(label : String, raw : String, command : Command?) : Int64
    raw.to_i64?(prefix: true, underscore: true) ||
      raise ParseError.new(%(#{label}: expected a valid 64 bit int but got #{raw.inspect}), command)
  end

  # Returns *raw* as a bool the way kong's bool mapper reads it.
  def self.parse_bool(flag : Flag, raw : String, command : Command? = nil) : Bool
    case raw.downcase
    when "true", "1", "yes", "t" then true
    when "false", "0", "no", "f" then false
    else
      raise ParseError.new(%(--#{flag.name}: bool value must be true, 1, yes, false, 0 or no but got #{raw.inspect}), command)
    end
  end

  # Returns *message* with kong's "did you mean" suffix for the *haystack* entries close to *needle*.
  def self.candidates(needle : String, haystack : Array(String), message : String) : String
    close = haystack.select { |c| c.starts_with?(needle) || Levenshtein.distance(c, needle) <= 2 }.map(&.inspect)
    case close.size
    when 0 then message
    when 1 then "#{message}, did you mean #{close[0]}?"
    else        "#{message}, did you mean one of #{close.join(", ")}?"
    end
  end
end
