module Conchula::Commands::Shell
  # Words that open and close a compound command, and by how much.
  KEYWORDS = {"if" => 1, "case" => 1, "for" => 1, "while" => 1, "until" => 1, "select" => 1, "{" => 1,
              "fi" => -1, "esac" => -1, "done" => -1, "}" => -1}
  # Words after which a command starts.
  LEADERS = %w(if then else elif do while until ! { time)

  # Returns whether *text* reads as a shell command that goes on: a trailing `\`, `|`, `&&` or `||`, an open
  # quote or parenthesis, an `if`, `case`, loop or `{` without its end, or a heredoc without its end line.
  def self.incomplete?(text : String) : Bool
    chars = text.chars
    quote : Char? = nil
    depth = 0
    balance = 0
    heredocs = [] of {String, Bool}
    word = String::Builder.new
    command = true
    trailing = false
    ends = ->(w : String) do
      unless w.empty?
        balance += KEYWORDS[w]? || 0 if command
        command = command && (LEADERS.includes?(w) || KEYWORDS[w]?.try(&.> 0) || false)
        trailing = false
      end
      nil
    end
    i = 0
    while i < chars.size
      c = chars[i]
      if q = quote
        if c == '\\' && q != '\''
          i += 2
          next
        end
        quote = nil if c == q
        i += 1
        next
      end
      case c
      when '\\'
        return true if i == chars.size - 1
        word << c << chars[i + 1]
        i += 2
        next
      when '\'', '"', '`'
        quote = c
        word << c
      when '#'
        if word.empty?
          while i + 1 < chars.size && chars[i + 1] != '\n'
            i += 1
          end
        else
          word << c
        end
      when ' ', '\t'
        ends.call(word.to_s)
        word = String::Builder.new
      when '\n'
        ends.call(word.to_s)
        word = String::Builder.new
        command = true unless trailing
        until heredocs.empty?
          term, dash = heredocs.shift
          loop do
            return true if i + 1 >= chars.size
            stop = (i + 1...chars.size).find { |k| chars[k] == '\n' } || chars.size
            line = chars[i + 1...stop].join
            i = stop
            break if (dash ? line.lstrip('\t') : line) == term
          end
        end
      when ';', '&', '|', '(', ')', '<'
        ends.call(word.to_s)
        word = String::Builder.new
        case c
        when ';'
          command = true
          trailing = false
        when '&', '|'
          double = chars[i + 1]? == c
          i += 1 if double
          trailing = double || c == '|'
          command = true
        when '('
          depth += 1
          command = true
        when ')'
          depth -= 1
          command = true
        when '<'
          if chars[i + 1]? == '<' && chars[i + 2]? != '<'
            i += 2
            dash = chars[i]? == '-'
            i += 1 if dash
            while chars[i]?.try(&.in?(' ', '\t'))
              i += 1
            end
            start = i
            while (d = chars[i]?) && !d.whitespace? && !d.in?(';', '&', '|', '<', '>', '(', ')')
              i += 1
            end
            term = chars[start...i].join.delete("'\"\\")
            heredocs << {term, dash} unless term.empty?
            next
          end
        end
      else
        word << c
      end
      i += 1
    end
    ends.call(word.to_s)
    !quote.nil? || depth > 0 || balance > 0 || !heredocs.empty? || trailing
  end
end
