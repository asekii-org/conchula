module Conchula::Commands
  # `conchula format`: renders markdown, code, emoji shortcodes or a template.
  module Format
    alias Value = GoTemplate::Value

    def self.run(v : CLI::Values) : Nil
      texts = v.strings("template")
      input = texts.empty? ? Stdin.read(strip_ansi: v.bool("strip-ansi")) || "" : texts.join('\n')
      output = case v.string("type")
               when "code"     then Markdown.code(input, v.string("language"))
               when "emoji"    then Markdown.emoji(input)
               when "template" then template(input)
               else                 Markdown.markdown(input, v.string("theme"))
               end
      Conchula.print(output)
    end

    # Returns *input* executed as a Go template with conchula's styling functions.
    #
    # Raises `Error` prefixed "unable to parse template: " on a syntax error, and with Go's
    # execution message when a function fails.
    def self.template(input : String) : String
      tpl = begin
        GoTemplate::Template.new("tpl", input, FUNCTIONS)
      rescue e : GoTemplate::Error
        raise Error.new("unable to parse template: #{e.message}")
      end
      tpl.execute
    end

    # Returns *values[i]* as a string the way a Go `values[i].(string)` assertion does.
    private def self.string_at(values : Array(Value), i : Int32) : String
      if i < 0 || i >= values.size
        detail = i < 0 ? "[#{i}]" : "[#{i}] with length #{values.size}"
        raise GoTemplate::CallError.new("runtime error: index out of range #{detail}")
      end
      value = values[i]
      return value if value.is_a?(String)
      type = value.nil? ? "nil" : GoFmt.type_name(value)
      raise GoTemplate::CallError.new("interface conversion: interface {} is #{type}, not string")
    end

    private def self.styler(&apply : Style -> Style) : GoTemplate::Function
      GoTemplate::Function.new(Array(GoTemplate::Param).new, GoTemplate::Param::Any,
        ->(values : Array(Value)) { apply.call(Style.new).render(string_at(values, 0)).as(Value) })
    end

    private def self.colorer(&apply : Style, Array(Value) -> Style) : GoTemplate::Function
      GoTemplate::Function.new(Array(GoTemplate::Param).new, GoTemplate::Param::Any,
        ->(values : Array(Value)) { apply.call(Style.new, values).render(string_at(values, values.size - 1)).as(Value) })
    end

    FUNCTIONS = {
      "Color" => colorer do |s, values|
        case values.size
        when 2 then s.foreground(string_at(values, 0))
        when 3 then s.foreground(string_at(values, 0)).background(string_at(values, 1))
        else        s
        end
      end,
      "Foreground" => colorer { |s, values| values.size == 2 ? s.foreground(string_at(values, 0)) : s },
      "Background" => colorer { |s, values| values.size == 2 ? s.background(string_at(values, 0)) : s },
      "Bold"       => styler(&.bold),
      "Faint"      => styler(&.faint),
      "Italic"     => styler(&.italic),
      "Underline"  => styler(&.underline),
      "Overline"   => styler { |s| s },
      "Blink"      => styler(&.blink),
      "Reverse"    => styler(&.reverse),
      "CrossOut"   => styler(&.strikethrough),
    }
  end
end
