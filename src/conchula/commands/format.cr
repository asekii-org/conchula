module Conchula::Commands
  # `conchula format`: renders markdown, code, emoji shortcodes or a template.
  module Format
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

    # Returns *input* with each `{…}` segment replaced by its text in the style its flags describe.
    #
    # A segment holds the arguments of `conchula style`, quoted the way a shell quotes them; the words that are
    # not flags join with spaces: `{--bold --foreground 212 done}`. `\{` and `\}` stand for literal braces.
    #
    # Raises `Error` prefixed "unable to parse template: " for an unclosed or nested brace, an unmatched quote,
    # or flags `conchula style` rejects.
    def self.template(input : String) : String
      Template.new(input, Conchula.app, Conchula.context.env).render
    end

    # Renders one template; holds the reader so every step moves the same position.
    private class Template
      @reader : Char::Reader

      def initialize(input : String, @app : CLI::App, @env : Hash(String, String))
        @reader = Char::Reader.new(input)
      end

      def render : String
        String.build do |io|
          while @reader.has_next?
            case char = @reader.current_char
            when '\\'
              escaped = @reader.peek_next_char
              if escaped.in?('{', '}')
                io << escaped
                @reader.next_char
              else
                io << char
              end
            when '{'
              io << style(scan_segment)
            else
              io << char
            end
            @reader.next_char
          end
        end
      end

      # Returns the text of the segment whose `{` the reader is on, leaving the reader on its `}`.
      private def scan_segment : String
        start = @reader.pos
        quote = nil.as(Char?)
        loop do
          char = advance(start, quote)
          case {quote, char}
          when {nil, '}'}
            return @reader.string.byte_slice(start + 1, @reader.pos - start - 1)
          when {nil, '{'}
            raise Template.error("nested { at offset #{@reader.pos} in the segment at offset #{start}")
          when {nil, '\''}, {nil, '"'}
            quote = char
          when {quote, quote}
            quote = nil
          when {nil, '\\'}, {'"', '\\'}
            advance(start, quote)
          end
        end
      end

      # Moves the reader to the next character of the segment at *start* and returns it.
      private def advance(start : Int32, quote : Char?) : Char
        char = @reader.next_char
        return char if @reader.has_next?
        raise Template.error(quote ? "unmatched #{quote} in the segment at offset #{start}" : "unclosed { at offset #{start}")
      end

      # Returns the words of *source* styled by the `conchula style` flags among them.
      private def style(source : String) : String
        values = @app.parse(["style"] + Process.parse_arguments(source), @env)
        raise Template.error("{#{source}} does not style text") unless values.is_a?(CLI::Values)
        StyleCommand.render(values, values.strings("text").join(' '))
      rescue ex : CLI::ParseError | ArgumentError
        raise Template.error("{#{source}}: #{ex.message}")
      end

      def self.error(message : String) : Error
        Error.new("unable to parse template: #{message}")
      end
    end
  end
end
