module Conchula
  # Go's `strconv` parsing of quoted strings and numeric literals.
  module GoStrconv
    SIMPLE_ESCAPES = {'a' => '\a', 'b' => '\b', 'f' => '\f', 'n' => '\n', 'r' => '\r', 't' => '\t', 'v' => '\v', '\\' => '\\'}

    # Returns the string a Go double-quoted, back-quoted or single-quoted literal denotes, or nil if it is malformed.
    def self.unquote(literal : String) : String?
      return nil if literal.size < 2
      quote = literal[0]
      return nil unless literal[-1] == quote
      body = literal[1...-1]
      case quote
      when '`'
        return nil if body.includes?('`')
        body.delete('\r')
      when '"', '\''
        return nil if body.includes?('\n')
        String.build do |io|
          count = 0
          until body.empty?
            char, body = unquote_char(body, quote) || return nil
            io << char
            count += 1
          end
          return nil if quote == '\'' && count != 1
        end
      end
    end

    # Returns the first character the escaped text *s* denotes inside a *quote* literal and the remaining text, or nil.
    def self.unquote_char(s : String, quote : Char) : {Char, String}?
      return nil if s.empty?
      c = s[0]
      return nil if c == quote && (quote == '\'' || quote == '"')
      return {c, s[1..]} unless c == '\\'
      return nil if s.size < 2
      e = s[1]
      rest = s[2..]
      if simple = SIMPLE_ESCAPES[e]?
        return {simple, rest}
      end
      case e
      when 'x', 'u', 'U'
        n = e == 'x' ? 2 : e == 'u' ? 4 : 8
        return nil if rest.size < n
        value = rest[0, n].to_i?(16) || return nil
        return nil if e != 'x' && (value > 0x10FFFF || value.in?(0xD800..0xDFFF))
        {value.chr, rest[n..]}
      when '0'..'7'
        return nil if rest.size < 2
        value = s[1, 3].to_i?(8) || return nil
        return nil if value > 255
        {value.chr, rest[2..]}
      when '\'', '"'
        return nil unless e == quote
        {e, rest}
      else
        nil
      end
    end

    # Returns the integer *text* denotes with Go's base prefixes and underscores, or nil if invalid or out of range.
    def self.parse_int(text : String) : Int64?
      negative = text.starts_with?('-')
      digits = text.starts_with?('-') || text.starts_with?('+') ? text[1..] : text
      magnitude = parse_uint(digits) || return nil
      if negative
        return nil if magnitude > Int64::MAX.to_u64 + 1
        magnitude == Int64::MAX.to_u64 + 1 ? Int64::MIN : -magnitude.to_i64
      else
        return nil if magnitude > Int64::MAX.to_u64
        magnitude.to_i64
      end
    end

    # Returns the unsigned integer *text* denotes with Go's base prefixes and underscores, or nil.
    def self.parse_uint(text : String) : UInt64?
      return nil if text.empty?
      base = 10
      body = text
      if text.size > 1 && text[0] == '0'
        case text[1].downcase
        when 'x' then base, body = 16, text[2..]
        when 'o' then base, body = 8, text[2..]
        when 'b' then base, body = 2, text[2..]
        else          base, body = 8, text[1..]
        end
        body = body.lchop('_') if base != 8 || text[1].downcase == 'o'
      end
      return nil unless underscores_ok?(body)
      body = body.delete('_')
      return nil if body.empty?
      body.to_u64?(base: base, whitespace: false, underscore: false, prefix: false, strict: true)
    end

    # Returns the float *text* denotes in Go's decimal or hexadecimal syntax, or nil.
    def self.parse_float(text : String) : Float64?
      unsigned = text.lchop('+').lchop('-')
      hex = unsigned.downcase.starts_with?("0x")
      return nil if hex && !unsigned.downcase.includes?('p')
      return nil unless underscores_ok?(hex ? unsigned[2..] : unsigned)
      text.delete('_').to_f?(whitespace: false, strict: true)
    end

    private def self.underscores_ok?(s : String) : Bool
      prev = '0'
      s.each_char do |c|
        if c == '_'
          return false unless prev.ascii_alphanumeric?
        elsif prev == '_' && !c.ascii_alphanumeric?
          return false
        end
        prev = c
      end
      prev != '_'
    end
  end
end
