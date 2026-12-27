module Conchula::Widgets
  # Finds where the characters a reader sees (grapheme clusters) start in a line of code points, so that the cursor
  # and deleting step over an emoji or an accented letter as one.
  # :nodoc:
  module Clusters
    # Returns the start of the cluster before index *col* of *line*, 0 at the start.
    def self.before(line : Array(Char), col : Int32) : Int32
      return 0 if col <= 0
      start = 0
      UnicodeUtil::Cells.each_cluster(line[0, Math.min(col, line.size)]) do |index, _, _|
        start = index
      end
      start
    end

    # Returns the end of the cluster at index *col* of *line*, the line's size at its end.
    def self.after(line : Array(Char), col : Int32) : Int32
      return line.size if col >= line.size
      stop = col + 1
      UnicodeUtil::Cells.each_cluster(line[col..]) do |index, size, _|
        stop = col + index + size
        break
      end
      stop
    end
  end
end
