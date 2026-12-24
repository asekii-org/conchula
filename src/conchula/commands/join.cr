module Conchula::Commands
  # `conchula join`: places text blocks side by side or stacked.
  module Join
    def self.run(v : CLI::Values) : Nil
      pos = Pos::NAMED[v.string("align")]? || Pos::LEFT
      texts = v.strings("text")
      joined = v.bool("vertical") ? Conchula.join_vertical(pos, texts) : Conchula.join_horizontal(pos, texts)
      Conchula.puts(joined)
    end
  end
end
