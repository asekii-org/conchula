module Conchula
  CLI.declare StyleCommand, "Apply coloring, borders, spacing to text", cli_only: %w[strip-ansi], command: "style" do
    arg("text", :strings, "Text to which to apply the style", optional: true)
    flag("trim", :bool, "Trim whitespaces on every input line", default: "false")
    flag("strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true)
    styles(env: "", visible: true)

    # Returns *text* with colors, borders and spacing applied.
    #
    # ```
    # puts Conchula.style("Done", border: :rounded, padding: {0, 1}, foreground: "212")
    # ```
    def style(text : String) : String
      Commands::StyleCommand.render(text, settings.style, settings.trim?)
    end
  end
end

module Conchula::Commands
  # `conchula style`: prints text with colors, borders and spacing.
  module StyleCommand
    def self.run(v : CLI::Values) : Nil
      texts = v.strings("text")
      text = if texts.empty?
               Stdin.read(strip_ansi: v.bool("strip-ansi")).presence ||
                 raise Error.new("no input provided, see `conchula style --help`")
             else
               texts.join('\n')
             end
      Conchula.puts(render(v, text))
    end

    # Returns *text* with the style that the flags in *v* describe.
    def self.render(v : CLI::Values, text : String) : String
      render(text, v.style, v.bool("trim"))
    end

    # Returns *text* in *style*, without the spaces around each line if *trim*.
    def self.render(text : String, style : Style, trim : Bool) : String
      text = text.split('\n').join('\n', &.strip) if trim
      style.render(text)
    end
  end
end
