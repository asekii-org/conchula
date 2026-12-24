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
      text = text.split('\n').join('\n', &.strip) if v.bool("trim")
      v.style.render(text)
    end
  end
end
