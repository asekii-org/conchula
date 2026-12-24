module Conchula
  # Fuzzy matching in the style of Sublime Text, ported from sahilm/fuzzy.
  module Fuzzy
    FIRST_CHAR_MATCH_BONUS             =  10
    MATCH_FOLLOWING_SEPARATOR_BONUS    =  20
    CAMEL_CASE_MATCH_BONUS             =  20
    ADJACENT_MATCH_BONUS               =   5
    UNMATCHED_LEADING_CHAR_PENALTY     =  -5
    MAX_UNMATCHED_LEADING_CHAR_PENALTY = -15
    SEPARATORS                         = {'/', '-', '_', ' ', '.', '\\'}

    # A string that matched, with the byte offsets of the matched characters.
    record Match, str : String, index : Int32 = 0, matched_indexes : Array(Int32) = [] of Int32, score : Int32 = 0

    # Returns the matches of *pattern* in *data*, best first; ties keep their order.
    def self.find(pattern : String, data : Array(String)) : Array(Match)
      find_no_sort(pattern, data).sort_by! { |m| -m.score }
    end

    # Returns the matches of *pattern* in *data* in the order of *data*.
    def self.find_no_sort(pattern : String, data : Array(String)) : Array(Match)
      matches = [] of Match
      return matches if pattern.empty?
      runes = pattern.chars
      data.each_with_index do |str, index|
        next unless subsequence?(runes, str)
        clean = (nul = str.index('\0')) ? str[0, nul] : str
        indexes = [] of Int32
        total = 0
        pattern_index = 0
        best_score = -1
        matched_index = -1
        adjacent_bonus = 0
        last = '\0'
        last_index = 0
        chars = clean.chars
        offsets = [] of Int32
        offset = 0
        chars.each do |c|
          offsets << offset
          offset += c.bytesize
        end
        chars.each_with_index do |candidate, k|
          j = offsets[k]
          if equal_fold?(candidate, runes[pattern_index])
            score = 0
            score += FIRST_CHAR_MATCH_BONUS if j == 0
            score += CAMEL_CASE_MATCH_BONUS if last.lowercase? && candidate.uppercase?
            score += MATCH_FOLLOWING_SEPARATOR_BONUS if j != 0 && SEPARATORS.includes?(last)
            unless indexes.empty?
              bonus = indexes.last == last_index ? adjacent_bonus * 2 + ADJACENT_MATCH_BONUS : 0
              score += bonus
              adjacent_bonus += bonus
            end
            if score > best_score
              best_score = score
              matched_index = j
            end
          end
          next_p = pattern_index < runes.size - 1 ? runes[pattern_index + 1] : '\0'
          next_c = k + 1 < chars.size ? chars[k + 1] : '\0'
          if (equal_fold?(next_p, next_c) || next_c == '\0') && matched_index > -1
            if indexes.empty?
              best_score += Math.max(matched_index * UNMATCHED_LEADING_CHAR_PENALTY, MAX_UNMATCHED_LEADING_CHAR_PENALTY)
            end
            total += best_score
            indexes << matched_index
            best_score = -1
            pattern_index += 1
          end
          last_index = j
          last = candidate
        end
        total += indexes.size - clean.bytesize
        matches << Match.new(str, index, indexes, total) if indexes.size == runes.size
      end
      matches
    end

    # Whether *str*, up to its first NUL, holds all of *runes* in order: every match does, and most strings don't.
    private def self.subsequence?(runes : Array(Char), str : String) : Bool
      found = 0
      str.each_char do |c|
        break if c == '\0'
        next unless equal_fold?(c, runes[found])
        found += 1
        return true if found == runes.size
      end
      false
    end

    # Returns whether *a* and *b* are equal under simple Unicode case folding.
    def self.equal_fold?(a : Char, b : Char) : Bool
      return true if a == b
      a, b = b, a if a < b
      if a.ord < 0x80
        return 'A' <= b <= 'Z' && a.ord == b.ord + 32
      end
      a.downcase == b.downcase || a.upcase == b.upcase
    end
  end
end
