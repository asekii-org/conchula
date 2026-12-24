module Conchula
  # Go-style duration strings such as `1h30m`, `1.5s` or `300ms`.
  module Duration
    UNITS = {
      "ns" => 1_i64,
      "us" => 1_000_i64,
      "µs" => 1_000_i64,
      "μs" => 1_000_i64,
      "ms" => 1_000_000_i64,
      "s"  => 1_000_000_000_i64,
      "m"  => 60_000_000_000_i64,
      "h"  => 3_600_000_000_000_i64,
    }

    # Returns the span *str* describes.
    #
    # Raises `ArgumentError` with Go's message (`time: invalid duration "x"`) when *str* is malformed.
    def self.parse(str : String) : Time::Span
      orig = str
      s = str
      neg = false
      if s.starts_with?('-') || s.starts_with?('+')
        neg = s[0] == '-'
        s = s[1..]
      end
      return Time::Span.zero if s == "0"
      raise invalid(orig) if s.empty?
      total = 0.0
      until s.empty?
        unless s[0].ascii_number? || s[0] == '.'
          raise invalid(orig)
        end
        i = 0
        while i < s.size && s[i].ascii_number?
          i += 1
        end
        int_part = s[0, i]
        frac_part = ""
        if i < s.size && s[i] == '.'
          j = i + 1
          while j < s.size && s[j].ascii_number?
            j += 1
          end
          frac_part = s[i + 1, j - i - 1]
          i = j
        end
        raise invalid(orig) if int_part.empty? && frac_part.empty?
        k = i
        while k < s.size && !s[k].ascii_number? && s[k] != '.'
          k += 1
        end
        unit = s[i, k - i]
        raise ArgumentError.new(%(time: missing unit in duration #{orig.inspect})) if unit.empty?
        mult = UNITS[unit]? || raise ArgumentError.new(%(time: unknown unit #{unit.inspect} in duration #{orig.inspect}))
        value = (int_part.empty? ? 0.0 : int_part.to_f) + (frac_part.empty? ? 0.0 : "0.#{frac_part}".to_f)
        total += value * mult
        s = s[k..]
      end
      ns = total.round.to_i64
      Time::Span.new(nanoseconds: neg ? -ns : ns)
    end

    private def self.invalid(str : String) : ArgumentError
      ArgumentError.new(%(time: invalid duration #{str.inspect}))
    end
  end
end
