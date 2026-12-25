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
    getter env : String?
    getter short : Char?
    getter? negatable : Bool
    getter group : String?
    getter? hidden : Bool
    getter choices : Array(String)?
    getter type_name : String?

    def initialize(@name, @kind, @help = "", @default = nil, @env = nil, @short = nil, @negatable = false,
                   @group = nil, @hidden = false, @choices = nil, @type_name = nil)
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
    getter env : String?
    getter choices : Array(String)?
    getter? required : Bool

    def initialize(@name, @kind, @help = "", @default = nil, @env = nil, optional : Bool = false, @choices = nil)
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

  # One flag of a style flag group. *shown* fields appear in the help of every command that has the group.
  # :nodoc:
  record StyleField, name : String, help : String, kind : Kind = Kind::String, default : String = "",
    choices : Array(String)? = nil, shown : Bool = false

  # The fields of a style flag group, in help order.
  # :nodoc:
  STYLE_FIELDS = [
    StyleField.new("foreground", "Foreground Color", shown: true),
    StyleField.new("background", "Background Color", shown: true),
    StyleField.new("border", "Border Style", default: "none", choices: %w(none hidden normal rounded thick double)),
    StyleField.new("border-background", "Border Background Color"),
    StyleField.new("border-foreground", "Border Foreground Color"),
    StyleField.new("align", "Text Alignment", default: "left", choices: %w(left center right bottom middle top)),
    StyleField.new("height", "Text height", Kind::Int, "0"),
    StyleField.new("width", "Text width", Kind::Int, "0"),
    StyleField.new("margin", "Text margin", default: "0 0"),
    StyleField.new("padding", "Text padding", default: "0 0"),
    StyleField.new("bold", "Bold text", Kind::Bool, "false"),
    StyleField.new("faint", "Faint text", Kind::Bool, "false"),
    StyleField.new("italic", "Italicize text", Kind::Bool, "false"),
    StyleField.new("strikethrough", "Strikethrough text", Kind::Bool, "false"),
    StyleField.new("underline", "Underline text", Kind::Bool, "false"),
  ]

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

    # Adds a subcommand without an action and returns it, for a caller that acts on the parsed values itself.
    def command(name : String, help : String, hidden : Bool = false) : Command
      cmd = Command.new(name, help, hidden, self)
      @commands << cmd
      cmd
    end

    # Returns the subcommand named *name*, or nil.
    def [](name : String) : Command?
      @commands.find { |c| c.name == name }
    end

    # Returns the command names from the top-level command down to this one, joined by spaces; empty for `App#root`.
    def path : String
      above = @parent.try(&.path) || ""
      above.empty? ? @name : "#{above} #{@name}"
    end

    # Returns the flags of this command and its ancestors.
    def all_flags : Array(Flag)
      (p = @parent) ? p.all_flags + @flags : @flags
    end

    # Adds a flag; see `Flag.new` for the options.
    #
    # *env* names the environment variable the flag falls back to; true picks `CONCHULA_<COMMAND>_<NAME>`.
    def flag(name : String, kind : Kind, help : String = "", *, env : String | Bool = false, **options) : self
      @flags << Flag.new(name, kind, help, **options, env: env_name(name, env))
      self
    end

    # Adds a positional argument; see `Arg.new` for the options and `#flag` for *env*.
    def arg(name : String, kind : Kind, help : String = "", *, env : String | Bool = false, **options) : self
      @args << Arg.new(name, kind, help, **options, env: env_name(name, env))
      self
    end

    private def env_name(name : String, env : String | Bool) : String?
      return env if env.is_a?(String)
      "CONCHULA_#{path.partition(' ')[0]}_#{name}".upcase.tr("-.", "_") if env
    end

    # Declares the flags *names* mutually exclusive.
    def xor(*names : String) : self
      @xors << names.to_a
      self
    end

    # Adds the `--map` flag, keys to press in place of others, read from *env* as well; see `TUI::KeyMap`.
    def key_map(env : String = "CONCHULA_MAP") : self
      flag("map", :strings, "Press KEYS in place of KEY; empty KEYS ignore it", env: env,
        group: "Key Flags", type_name: "KEY=KEYS")
    end

    # Adds the `padding` style flag.
    def padding : self
      flag("padding", :string, "Padding", default: "0 0", group: "Style Flags", env: true)
    end

    # Adds a style flag group named `<prefix>foreground` and so on, read back with `Values#style`.
    #
    # *set* overrides defaults by field name; *visible* shows every field in help, as `conchula style` does.
    # *env* replaces the start of the environment variable names, `CONCHULA_<COMMAND>_<PREFIX>`.
    def styles(prefix : String = "", set : Hash(String, String)? = nil, *, env : String? = nil, visible : Bool = false) : self
      STYLE_FIELDS.each do |field|
        flag("#{prefix}#{field.name}", field.kind, field.help,
          default: set.try(&.[field.name]?) || field.default,
          env: env ? "#{env}#{field.name.upcase.tr("-", "_")}" : true,
          group: "Style Flags", hidden: !(field.shown || visible), choices: field.choices)
      end
      self
    end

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
      text.lstrip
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

    # Returns the value of *name* whatever its kind.
    def [](name : String) : Value
      @values[name]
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

    # Returns the strings of *name*, or nil when the command has no such flag or argument.
    def strings?(name : String) : Array(String)?
      @values[name]?.as?(Array(String))
    end

    def ints(name : String) : Array(Int32)
      @values[name].as(Array(Int64)).map(&.to_i32!)
    end

    # Returns the style built from the group added by `Command#styles` with *prefix*.
    def style(prefix : String = "") : Style
      CLI.build_style { |field| @values["#{prefix}#{field}"].to_s }
    end

    # Returns the group added by `Command#styles` with *prefix* as `--NAME=VALUE` arguments, to hand it to another
    # command with the same group.
    def style_args(prefix : String = "") : Array(String)
      STYLE_FIELDS.map { |field| "--#{prefix}#{field.name}=#{@values["#{prefix}#{field.name}"]}" }
    end
  end

  # Returns the style with the declared defaults of *set* over those of `STYLE_FIELDS`, as `Command#styles` gives them.
  def self.default_style(set : Hash(String, String)? = nil) : Style
    build_style { |field| set.try(&.[field]?) || STYLE_FIELDS.find! { |f| f.name == field }.default }
  end

  # Returns the style whose fields have the texts the block returns for their names.
  def self.build_style(& : String -> String) : Style
    int = ->(text : String) { text.to_i64.to_i32! }
    Style.new
      .background(yield "background")
      .foreground(yield "foreground")
      .border_background(yield "border-background")
      .border_foreground(yield "border-foreground")
      .align(Pos::NAMED[yield "align"]? || Pos::LEFT)
      .border(Border::NAMED[yield "border"]? || Border::NONE)
      .height(int.call(yield "height"))
      .width(int.call(yield "width"))
      .margin(*spacing(yield "margin"))
      .padding(*spacing(yield "padding"))
      .bold((yield "bold") == "true")
      .faint((yield "faint") == "true")
      .italic((yield "italic") == "true")
      .strikethrough((yield "strikethrough") == "true")
      .underline((yield "underline") == "true")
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
end
