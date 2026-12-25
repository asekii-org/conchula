module Conchula
  CLI.declare Format, "Format a string using a template", cli_only: %w[strip-ansi] do
    arg("template", :strings, "Template string to format (can also be provided via stdin)", optional: true)
    flag("theme", :string, "Glamour theme to use for markdown formatting", default: "pink", env: true)
    flag("language", :string, "Programming language to parse code", short: 'l', default: "", env: true)
    flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true)
    flag("type", :string, "Format to use (markdown,template,code,emoji)", short: 't', default: "markdown", env: true,
      choices: %w(markdown template code emoji))

    # Returns *text* rendered as Markdown, or as the kind *type* names.
    #
    # With `type: :template`, each `{…}` segment holds the flags of `conchula style` and the words to style:
    #
    # ```
    # Conchula.format("{--bold done} in 3s", type: :template)
    # ```
    #
    # *theme* applies to Markdown and *language* to code. Raises `Error` for a theme that cannot be read and for a
    # malformed template.
    def format(text : String) : String
      Commands::Format.render(text, settings, {} of String => String, code_theme: "dark")
    end
  end
end

module Conchula::Commands
  # `conchula format`: renders markdown, code, emoji shortcodes or a template.
  module Format
    def self.run(v : CLI::Values) : Nil
      texts = v.strings("template")
      input = texts.empty? ? Stdin.read(strip_ansi: v.bool("strip-ansi")) || "" : texts.join('\n')
      Conchula.print(render(input, Settings.new(v), Conchula.context.env))
    end

    # Returns *input* rendered as *settings* ask; template segments take their flag defaults from *env*.
    def self.render(input : String, settings : Settings, env : Hash(String, String),
                    code_theme : String = Markdown.code_theme) : String
      case settings.type
      when "code"     then Markdown.code(input, settings.language, code_theme)
      when "emoji"    then Markdown.emoji(input)
      when "template" then template(input, env)
      else                 Markdown.markdown(input, settings.theme)
      end
    end

    # Returns *input* with each `{…}` segment replaced by its text in the style its flags describe.
    #
    # A segment holds the arguments of `conchula style`, quoted the way a shell quotes them; the words that are
    # not flags join with spaces: `{--bold --foreground 212 done}`. `\{` and `\}` stand for literal braces.
    #
    # Raises `Error` prefixed "unable to parse template: " for an unclosed or nested brace, an unmatched quote,
    # or flags `conchula style` rejects.
    def self.template(input : String, env : Hash(String, String) = Conchula.context.env) : String
      Template.new(input, Conchula.app, env).render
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
