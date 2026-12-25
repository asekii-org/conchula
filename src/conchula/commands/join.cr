module Conchula
  CLI.declare Join, "Join text vertically or horizontally", cli_only: %w[horizontal] do
    arg("text", :strings, "Text to join.")
    flag("align", :string, "Text alignment", default: "left", choices: %w(left center right bottom middle top))
    flag("horizontal", :bool, "Join (potentially multi-line) strings horizontally")
    flag("vertical", :bool, "Join (potentially multi-line) strings vertically")

    # Returns the blocks of text in *texts* placed side by side, or stacked with *vertical*.
    #
    # ```
    # puts Conchula.join([Conchula.style("a", border: :rounded), "b"], align: :center)
    # ```
    def join(texts : Enumerable(String)) : String
      Commands::Join.join(texts.to_a, settings)
    end
  end
end

module Conchula::Commands
  # `conchula join`: places text blocks side by side or stacked.
  module Join
    def self.run(v : CLI::Values) : Nil
      Conchula.puts(join(v.strings("text"), Settings.new(v)))
    end

    # :nodoc:
    def self.join(texts : Array(String), settings : Settings) : String
      pos = Pos::NAMED[settings.align]? || Pos::LEFT
      settings.vertical? ? Conchula.join_vertical(pos, texts) : Conchula.join_horizontal(pos, texts)
    end
  end
end
