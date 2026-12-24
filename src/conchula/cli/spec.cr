module Conchula::CLI
  # The value type a flag or argument holds.
  enum Kind
    Bool
    String
    Int
    Duration
    Strings
    Ints

    def slice? : ::Bool
      strings? || ints?
    end

    # Returns the name kong uses in "expected X value" errors and placeholders.
    def type_name : ::String
      case self
      in .bool?              then "bool"
      in .string?, .strings? then "string"
      in .int?, .ints?       then "int"
      in .duration?          then "duration"
      end
    end
  end

  alias Value = Bool | String | Int64 | Time::Span | Array(String) | Array(Int64)

  # A command-line flag.
  class Flag
    getter name : String
    getter kind : Kind
    getter help : String
    getter default : String?
    getter envs : Array(String)
    getter short : Char?
    getter? negatable : Bool
    getter group : String?
    getter? hidden : Bool
    getter choices : Array(String)?
    getter type_name : String?

    def initialize(@name, @kind, @help = "", @default = nil, env : String | Array(String) | Nil = nil,
                   @short = nil, @negatable = false, @group = nil, @hidden = false,
                   choices : Array(String)? = nil, @type_name = nil)
      @envs = env.is_a?(String) ? [env] : (env || [] of String)
      @choices = choices
    end

    def bool? : Bool
      @kind.bool?
    end

    def long : String
      "--#{@name}"
    end

    def negated_long : String?
      @negatable ? "--no-#{@name}" : nil
    end
  end

  # A positional argument.
  class Arg
    getter name : String
    getter kind : Kind
    getter help : String
    getter default : String?
    getter envs : Array(String)
    getter? required : Bool

    def initialize(@name, @kind, @help = "", @default = nil, env : String | Array(String) | Nil = nil, optional : Bool = false)
      @envs = env.is_a?(String) ? [env] : (env || [] of String)
      @required = !optional && @default.nil?
    end

    def cumulative? : Bool
      @kind.slice?
    end

    # Returns the argument as usage shows it: `<name>`, `<name> ...`, `[<name>]`.
    def summary : String
      text = "<#{@name}>"
      text += " ..." if cumulative?
      @required ? text : "[#{text}]"
    end
  end

  # The fields of a style flag group, in help order: name, kind, help, env suffix, hidden in `Styles`.
  STYLE_FIELDS = [
    {"foreground", Kind::String, "Foreground Color", "FOREGROUND", false},
    {"background", Kind::String, "Background Color", "BACKGROUND", false},
    {"border", Kind::String, "Border Style", "BORDER", true},
    {"border-background", Kind::String, "Border Background Color", "BORDER_BACKGROUND", true},
    {"border-foreground", Kind::String, "Border Foreground Color", "BORDER_FOREGROUND", true},
    {"align", Kind::String, "Text Alignment", "ALIGN", true},
    {"height", Kind::Int, "Text height", "HEIGHT", true},
    {"width", Kind::Int, "Text width", "WIDTH", true},
    {"margin", Kind::String, "Text margin", "MARGIN", true},
    {"padding", Kind::String, "Text padding", "PADDING", true},
    {"bold", Kind::Bool, "Bold text", "BOLD", true},
    {"faint", Kind::Bool, "Faint text", "FAINT", true},
    {"italic", Kind::Bool, "Italicize text", "ITALIC", true},
    {"strikethrough", Kind::Bool, "Strikethrough text", "STRIKETHROUGH", true},
    {"underline", Kind::Bool, "Underline text", "UNDERLINE", true},
  ]

  # Defaults of the style flags before a group's overrides.
  STYLE_DEFAULTS = {
    "foreground" => "", "background" => "", "border" => "none", "border-background" => "",
    "border-foreground" => "", "align" => "left", "height" => "0", "width" => "0",
    "margin" => "0 0", "padding" => "0 0", "bold" => "false", "faint" => "false",
    "italic" => "false", "strikethrough" => "false", "underline" => "false",
  }

  STYLE_CHOICES = {
    "border" => %w(none hidden normal rounded thick double),
    "align"  => %w(left center right bottom middle top),
  }

  # A command: its arguments, flags and the code that runs it.
  class Command
    getter name : String
    getter help : String
    getter? hidden : Bool
    getter args = [] of Arg
    getter flags = [] of Flag
    getter xors = [] of Array(String)
    getter commands = [] of Command
    getter parent : Command?
    getter action : Proc(Values, Nil)?

    def initialize(@name, @help, @hidden = false, @parent = nil, &@action : Values -> Nil)
    end

    # :ditto:
    def initialize(@name, @help, @hidden = false, @parent = nil)
    end

    # Adds a subcommand run by *action* and returns it.
    def command(name : String, help : String, hidden : Bool = false, &action : Values -> Nil) : Command
      cmd = Command.new(name, help, hidden, self, &action)
      @commands << cmd
      cmd
    end

    # Returns the subcommand named *name*, or nil.
    def [](name : String) : Command?
      @commands.find { |c| c.name == name }
    end

    # Returns the command names from the top-level command down to this one, joined by spaces.
    def path : String
      (p = @parent) ? "#{p.path} #{@name}" : @name
    end

    # Returns the flags of this command and its ancestors.
    def all_flags : Array(Flag)
      (p = @parent) ? p.all_flags + @flags : @flags
    end

    # Adds a flag; see `Flag.new` for the options.
    def flag(name : String, kind : Kind, help : String = "", **options) : self
      @flags << Flag.new(name, kind, help, **options)
      self
    end

    # Adds a positional argument; see `Arg.new` for the options.
    def arg(name : String, kind : Kind, help : String = "", **options) : self
      @args << Arg.new(name, kind, help, **options)
      self
    end

    # Declares the flags *names* mutually exclusive.
    def xor(*names : String) : self
      @xors << names.to_a
      self
    end

    # Adds a style flag group named `<prefix>foreground` and so on, read back with `Values#style`.
    #
    # *set* overrides defaults by field name; *visible* shows every field in help, as `conchula style` does.
    def styles(prefix : String = "", envprefix : String = "", set : Hash(String, String)? = nil, visible : Bool = false) : self
      STYLE_FIELDS.each do |(field, kind, help, env, hidden)|
        default = set.try(&.[field]?) || STYLE_DEFAULTS[field]
        @flags << Flag.new("#{prefix}#{field}", kind, help, default: default, env: "#{envprefix}#{env}",
          group: "Style Flags", hidden: hidden && !visible, choices: STYLE_CHOICES[field]?)
      end
      self
    end

    # Returns the usage summary after the program name: `name <args> [flags]`.
    # Returns the usage summary kong prints: path, arguments or `<command>`, and `[flags]` unless no
    # optional flag applies.
    def summary : String
      text = path
      unless @args.empty?
        optional = 0
        parts = @args.map do |arg|
          next arg.summary if arg.required?
          optional += 1
          arg.summary.rchop(']')
        end
        text += " " + parts.join(' ') + "]" * optional
      else
        text += " <command>" unless @commands.empty?
      end
      # The parent's flags count; a top-level command's parent is the app, whose `--version` is optional.
      text += " [flags]" if (p = @parent).nil? || !(@flags + p.flags).empty?
      text
    end
  end

  # The parsed values of one command line.
  class Values
    getter command : Command

    def initialize(@command : Command, @values : Hash(String, Value), @set : Set(String))
    end

    # Returns whether *name* was given on the command line.
    def set?(name : String) : Bool
      @set.includes?(name)
    end

    def bool(name : String) : Bool
      @values[name].as(Bool)
    end

    def string(name : String) : String
      @values[name].as(String)
    end

    def int(name : String) : Int32
      @values[name].as(Int64).to_i32!
    end

    def duration(name : String) : Time::Span
      @values[name].as(Time::Span)
    end

    def strings(name : String) : Array(String)
      @values[name].as(Array(String))
    end

    def ints(name : String) : Array(Int32)
      @values[name].as(Array(Int64)).map(&.to_i32!)
    end

    # Returns the style built from the group added by `Command#styles` with *prefix*.
    def style(prefix : String = "") : Style
      align = Pos::NAMED[string("#{prefix}align")]? || Pos::LEFT
      border = Border::NAMED[string("#{prefix}border")]? || Border::NONE
      Style.new
        .background(string("#{prefix}background"))
        .foreground(string("#{prefix}foreground"))
        .border_background(string("#{prefix}border-background"))
        .border_foreground(string("#{prefix}border-foreground"))
        .align(align)
        .border(border)
        .height(int("#{prefix}height"))
        .width(int("#{prefix}width"))
        .margin(*CLI.spacing(string("#{prefix}margin")))
        .padding(*CLI.spacing(string("#{prefix}padding")))
        .bold(bool("#{prefix}bold"))
        .faint(bool("#{prefix}faint"))
        .italic(bool("#{prefix}italic"))
        .strikethrough(bool("#{prefix}strikethrough"))
        .underline(bool("#{prefix}underline"))
    end

    # Returns the group added by `Command#styles` with *prefix* as `--NAME=VALUE` arguments, to hand it to another
    # command with the same group.
    def style_args(prefix : String = "") : Array(String)
      STYLE_FIELDS.map { |field| "--#{prefix}#{field[0]}=#{@values["#{prefix}#{field[0]}"]}" }
    end
  end

  # Returns CSS-style spacing ("1", "1 2" or "1 2 3 4") as top, right, bottom, left; zeros when malformed.
  def self.spacing(s : String) : {Int32, Int32, Int32, Int32}
    tokens = s.split(' ')
    ints = tokens.map(&.to_i?)
    return {0, 0, 0, 0} if ints.any?(&.nil?)
    v = ints.map(&.not_nil!)
    case v.size
    when 1 then {v[0], v[0], v[0], v[0]}
    when 2 then {v[0], v[1], v[0], v[1]}
    when 4 then {v[0], v[1], v[2], v[3]}
    else        {0, 0, 0, 0}
    end
  end

  # Returns *s* quoted the way Go's `strconv.Quote` does.
  def self.go_quote(s : String) : String
    GoFmt.quote(s)
  end
end
