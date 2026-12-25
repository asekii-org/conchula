module Conchula::CLI
  # :nodoc:
  #
  # Declares a command once and generates both of its interfaces, so a flag added here reaches the command line, the
  # help, the completions and the Crystal method together:
  #
  # - `Commands::NAME.register(app)` adds the command to the CLI. The declaration lines are calls of `Command`,
  #   passed on as written. The CLI calls `Commands::NAME.run(values)`.
  # - `Commands::NAME::Settings` holds the flags as typed values. `Settings.new(values)` takes them from the
  #   command line, `Settings.new(**named)` from Crystal, with the declared defaults.
  # - Every `def` in the block becomes a method of `Conchula` that also takes each flag as a named argument. Its body
  #   finds them in `settings`.
  #
  # `flag "show-help"` becomes the argument `show_help`, `styles "cursor."` becomes `cursor_style`, `styles ""` becomes
  # `style`. `styles` without a prefix takes the style fields themselves as arguments of the method. Flags listed in
  # *cli_only*, styles by their prefix, stay out of `Settings` and the methods. Arguments (`arg`) are declared by
  # the `def` itself. *command* names the command when it is not *name* in lower case.
  macro declare(name, help, cli_only = [] of String, command = nil, &block)
    {% body = block.body
       lines = body.is_a?(Expressions) ? body.expressions : [body]
       calls = lines.select(&.is_a?(Call))
       methods = lines.select(&.is_a?(Def))
       params = [] of Nil
       passed = [] of Nil
       getters = [] of Nil
       stored = [] of Nil
       parsed = [] of Nil
       docs = [] of Nil
       flags = [] of Nil
       fields = false

       lines.each do |line|
         line.raise "expected a flag, arg, styles, padding, key_map, xor or def" unless line.is_a?(Call) || line.is_a?(Def)
       end

       calls.each do |call|
         kind = call.name.stringify
         if kind == "flag"
           flag = call.args[0]
           flags << flag
           unless cli_only.includes?(flag)
             id = flag.tr("-.", "__").id
             default = nil
             choices = nil
             if named = call.named_args
               named.each do |arg|
                 default = arg.value if arg.name.stringify == "default"
                 choices = arg.value if arg.name.stringify == "choices"
               end
             end
             type = call.args[1]
             if type == :bool
               params << "#{id} : Bool = #{(default == "true").id}".id
               getters << "getter? #{id} : Bool".id
               stored << "@#{id} = #{id}".id
             elsif type == :int
               params << "#{id} : Int32 = #{(default || "0").id}".id
               getters << "getter #{id} : Int32".id
               stored << "@#{id} = #{id}".id
             elsif type == :string && choices
               params << "#{id} : String | Symbol = #{default || ""}".id
               getters << "getter #{id} : String".id
               stored << "@#{id} = CLI.choice(#{id.stringify}, #{id}, #{choices})".id
             elsif type == :string
               params << "#{id} : String = #{default || ""}".id
               getters << "getter #{id} : String".id
               stored << "@#{id} = #{id}".id
             elsif type == :duration
               span = !default || default == "0s" ? "Time::Span.zero" : "Duration.parse(#{default})"
               params << "#{id} : Time::Span = #{span.id}".id
               getters << "getter #{id} : Time::Span".id
               stored << "@#{id} = #{id}".id
             elsif type == :strings
               call.raise "a list flag with a default needs support in CLI.declare" unless !default || default == ""
               params << "#{id} : Enumerable(String) = [] of String".id
               getters << "getter #{id} : Array(String)".id
               stored << "@#{id} = #{id}.to_a".id
             elsif type == :ints
               call.raise "a list flag with a default needs support in CLI.declare" if default
               params << "#{id} : Enumerable(Int32) = [] of Int32".id
               getters << "getter #{id} : Array(Int32)".id
               stored << "@#{id} = #{id}.to_a".id
             else
               call.raise "no Crystal type for flag kind #{type}"
             end
             passed << "#{id}: #{id}".id
             parsed << "#{id}: values.#{type.id}(#{flag})".id
             # The methods do not read stdin.
             docs << "*#{id}*: #{call.args[2].gsub(/ \(can (also )?be passed via stdin\)/, "").id}".id
           end
         elsif kind == "styles" && call.args.empty?
           fields = true
           getters << "getter style : Style".id
           stored << "@style = CLI.restyle(CLI.default_style(nil), style)".id
           passed << "style: style".id
           parsed << "style: values.style".id
           docs << "*style*: The fields of the style, as in `Style#merge`".id
         elsif kind == "styles"
           prefix = call.args[0]
           flags << prefix
           unless cli_only.includes?(prefix)
             id = prefix.empty? ? "style".id : "#{prefix.gsub(/\.$/, "").tr("-", "_").id}_style".id
             params << "#{id} : Style | NamedTuple = NamedTuple.new".id
             getters << "getter #{id} : Style".id
             stored << "@#{id} = CLI.restyle(CLI.default_style(#{call.args[1] || "nil".id}), #{id})".id
             passed << "#{id}: #{id}".id
             parsed << "#{id}: values.style(#{prefix})".id
             docs << "*#{id}*: A `Style`, or the fields to change in the default one, as in `Style#merge`".id
           end
         elsif kind == "padding"
           params << "padding : Style::Spacing = 0".id
           getters << "getter padding : {Int32, Int32, Int32, Int32}".id
           stored << "@padding = Style.sides(padding)".id
           passed << "padding: padding".id
           parsed << "padding: CLI.spacing(values.string(\"padding\"))".id
           docs << "*padding*: Space around it, in the order of CSS".id
         elsif kind != "arg" && kind != "key_map" && kind != "xor"
           call.raise "unknown declaration '#{kind.id}'"
         end
       end

       cli_only.each { |flag| flag.raise "cli_only names no declared flag: #{flag}" unless flags.includes?(flag) } %}

    module Commands::{{name}}
      # :nodoc:
      def self.register(app : CLI::App | CLI::Command) : Nil
        command = app.command({{command || name.stringify.downcase}}, {{help}}) { |values| run(values) }
        {% for call in calls %}
          command.{{call}}
        {% end %}
      end

      # :nodoc:
      struct Settings
        {% for getter in getters %}
          {{getter}}
        {% end %}

        def initialize(*, {{params.splat}}{% if fields %}, style : Style | NamedTuple = NamedTuple.new{% end %})
          {% for line in stored %}
            {{line}}
          {% end %}
        end

        def self.new(values : CLI::Values) : self
          new({{parsed.splat}})
        end
      end
    end

    {% for method in methods %}
      {% splat = method.splat_index
         positional = [] of Nil
         named = [] of Nil
         method.args.each_with_index do |arg, i|
           if splat && i > splat
             named << arg
           elsif i != splat
             positional << arg
           end
         end %}
      # {{method.doc_comment}}
      #
      {% for doc in docs %}
        # * {{doc}}
      {% end %}
      def self.{{method.name}}({% for arg in positional %}{{arg}}, {% end %}*, {% for arg in named %}{{arg}}, {% end %}{{params.splat}}{% if fields %}, **style{% end %}{% if method.block_arg %}, &{{method.block_arg}}{% end %}) : {{method.return_type}}{% unless method.free_vars.empty? %} forall {{method.free_vars.splat}}{% end %}
        settings = Commands::{{name}}::Settings.new({{passed.splat}})
        {{method.body}}
      end
    {% end %}
  end

  # :nodoc:
  def self.choice(name : String, value : String | Symbol, choices : Array(String)) : String
    value = value.to_s
    return value if choices.includes?(value)
    raise ArgumentError.new("unknown #{name} '#{value}', expected one of #{choices.join(", ")}")
  end

  # :nodoc:
  def self.restyle(default : Style, style : Style) : Style
    style
  end

  # :nodoc:
  def self.restyle(default : Style, fields : NamedTuple) : Style
    default.merge(**fields)
  end
end
