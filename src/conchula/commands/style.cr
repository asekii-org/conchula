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
      text = text.split('\n').join('\n', &.strip) if v.bool("trim")
      Conchula.puts(v.style.render(text))
    end
  end
end
