module Gum::Commands
  # `gum join`: places text blocks side by side or stacked.
  module Join
    def self.run(v : CLI::Values) : Nil
      pos = Pos::NAMED[v.string("align")]? || Pos::LEFT
      texts = v.strings("text")
      joined = v.bool("vertical") ? Gum.join_vertical(pos, texts) : Gum.join_horizontal(pos, texts)
      Gum.puts(joined)
    end
  end
end
