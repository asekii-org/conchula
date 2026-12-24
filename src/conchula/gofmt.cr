module Conchula
  # Go's `fmt` printing (`Sprintf`, `Sprint`, `Sprintln`) for the value types
  # gum's templates and log messages produce, including its error notations.
  module GoFmt
    # A Go value: `nil`, `bool`, `int`, `uint8`, `float64` or `string`.
    alias Arg = Nil | Bool | Int64 | UInt8 | Float64 | String

    # Flags, width and precision of one verb.
    private record Spec, minus = false, plus = false, sharp = false, space = false, zero = false,
      width : Int32? = nil, precision : Int32? = nil

    # Returns *format* with each verb replaced by the next of *args*.
    #
    # Verbs that do not apply to an argument print as `%!d(string=x)`; missing
    # arguments as `%!s(MISSING)`; leftover ones as `%!(EXTRA string=x)`.
    def self.sprintf(format : String, args : Array(String)) : String
      sprintf(format, args.map(&.as(Arg)))
    end

    # :ditto:
    def self.sprintf(format : String, args : Array(Arg)) : String
      chars = format.chars
      used = 0
      String.build do |io|
        i = 0
        while i < chars.size
          c = chars[i]
          if c != '%'
            io << c
            i += 1
            next
          end
          i += 1
          if i >= chars.size
            io << "%!(NOVERB)"
            break
          end

          minus = plus = sharp = space = zero = false
          while i < chars.size
            case chars[i]
            when '-' then minus = true
            when '+' then plus = true
            when '#' then sharp = true
            when ' ' then space = true
            when '0' then zero = true
            else          break
            end
            i += 1
          end

          width, i = number(chars, i)
          precision = nil
          if i < chars.size && chars[i] == '.'
            i += 1
            precision, i = number(chars, i)
            precision ||= 0
          end
          if i >= chars.size
            io << "%!(NOVERB)"
            break
          end

          verb = chars[i]
          i += 1
          if verb == '%'
            io << '%'
            next
          end
          if used >= args.size
            io << "%!" << verb << "(MISSING)"
            next
          end
          spec = Spec.new(minus, plus, sharp, space, zero && !minus, width, precision)
          format_arg(io, args[used], verb, spec)
          used += 1
        end
        if used < args.size
          io << "%!(EXTRA "
          args[used..].each_with_index do |a, k|
            io << ", " if k > 0
            io << type_name(a) << '='
            format_arg(io, a, 'v', Spec.new)
          end
          io << ')'
        end
      end
    end

    # Returns *args* printed with `%v`, with spaces between operands when neither is a string.
    def self.sprint(args : Array(Arg)) : String
      String.build do |io|
        args.each_with_index do |arg, i|
          io << ' ' if i > 0 && !arg.is_a?(String) && !args[i - 1].is_a?(String)
          format_arg(io, arg, 'v', Spec.new)
        end
      end
    end

    # Returns *args* printed with `%v`, separated by spaces and followed by a newline.
    def self.sprintln(args : Array(Arg)) : String
      String.build do |io|
        args.each_with_index do |arg, i|
          io << ' ' if i > 0
          format_arg(io, arg, 'v', Spec.new)
        end
        io << '\n'
      end
    end

    # Returns *value* printed with `%v`.
    def self.to_s(value : Arg) : String
      String.build { |io| format_arg(io, value, 'v', Spec.new) }
    end

    # Returns the Go type name of *value*.
    def self.type_name(value : Arg) : String
      case value
      in Nil     then "<nil>"
      in Bool    then "bool"
      in Int64   then "int"
      in UInt8   then "uint8"
      in Float64 then "float64"
      in String  then "string"
      end
    end

    # Returns *s* quoted the way Go's `strconv.Quote` does, between *quote* characters.
    def self.quote(s : String, quote : Char = '"') : String
      String.build do |io|
        io << quote
        s.each_char { |c| quote_char(io, c, quote) }
        io << quote
      end
    end

    private def self.quote_char(io : IO, c : Char, quote : Char) : Nil
      case c
      when quote then io << '\\' << c
      when '\\'  then io << "\\\\"
      when '\a'  then io << "\\a"
      when '\b'  then io << "\\b"
      when '\f'  then io << "\\f"
      when '\n'  then io << "\\n"
      when '\r'  then io << "\\r"
      when '\t'  then io << "\\t"
      when '\v'  then io << "\\v"
      else
        if c.ord < 0x20 || c.ord == 0x7f
          io << "\\x" << c.ord.to_s(16).rjust(2, '0')
        elsif GoUnicode.print?(c) || c == ' '
          io << c
        elsif c.ord < 0x10000
          io << "\\u" << c.ord.to_s(16).rjust(4, '0')
        else
          io << "\\U" << c.ord.to_s(16).rjust(8, '0')
        end
      end
    end

    private def self.format_arg(io : IO, arg : Arg, verb : Char, spec : Spec) : Nil
      if verb == 'T'
        return pad(io, type_name(arg), spec)
      end
      case arg
      in Nil
        verb == 'v' ? pad(io, "<nil>", spec) : (io << "%!" << verb << "(<nil>)")
      in Bool
        verb.in?('t', 'v') ? pad(io, arg.to_s, spec) : bad_verb(io, arg, verb)
      in Int64, UInt8
        format_integer(io, arg, verb, spec)
      in Float64
        format_float(io, arg, verb, spec)
      in String
        format_string(io, arg, verb, spec)
      end
    end

    private def self.bad_verb(io : IO, arg : Arg, verb : Char) : Nil
      io << "%!" << verb << '(' << type_name(arg) << '='
      format_arg(io, arg, 'v', Spec.new)
      io << ')'
    end

    # Writes *text* padded to the spec's width with spaces, or zeros when the zero flag is set.
    private def self.pad(io : IO, text : String, spec : Spec, zero : Bool = spec.zero) : Nil
      fill = (spec.width || 0) - text.size
      return io << text if fill <= 0
      if spec.minus
        io << text << " " * fill
      else
        io << (zero ? "0" : " ") * fill << text
      end
    end

    private def self.format_string(io : IO, s : String, verb : Char, spec : Spec) : Nil
      case verb
      when 's', 'v'
        pad(io, (p = spec.precision) ? s[0, Math.min(p, s.size)] : s, spec)
      when 'q'
        s = s[0, Math.min(p, s.size)] if p = spec.precision
        pad(io, spec.sharp && !s.includes?('`') && !s.includes?('\n') ? "`#{s}`" : quote(s), spec)
      when 'x', 'X'
        bytes = (p = spec.precision) ? s.to_slice[0, Math.min(p, s.bytesize)] : s.to_slice
        pad(io, hex(bytes, verb == 'X', spec.sharp, spec.space), spec)
      else
        bad_verb(io, s, verb)
      end
    end

    private def self.hex(bytes : Bytes, upper : Bool, sharp : Bool, space : Bool) : String
      digits = upper ? "0123456789ABCDEF" : "0123456789abcdef"
      String.build do |io|
        bytes.each_with_index do |b, k|
          io << ' ' if space && k > 0
          io << (upper ? "0X" : "0x") if sharp && (space || k == 0)
          io << digits[b >> 4] << digits[b & 0xF]
        end
      end
    end

    private def self.format_integer(io : IO, n : Int64 | UInt8, verb : Char, spec : Spec) : Nil
      value = n.to_i64
      case verb
      when 'c'
        return pad(io, rune(value).to_s, spec)
      when 'q'
        return pad(io, quote(rune(value).to_s, '\''), spec)
      when 'U'
        text = "U+" + value.abs.to_s(16).upcase.rjust(spec.precision || 4, '0')
        text += " '#{rune(value)}'" if spec.sharp && GoUnicode.print?(rune(value))
        return pad(io, text, spec, false)
      end
      base, prefix = case verb
                     when 'v', 'd' then {10, ""}
                     when 'b'      then {2, spec.sharp ? "0b" : ""}
                     when 'o'      then {8, spec.sharp ? "0" : ""}
                     when 'O'      then {8, "0o"}
                     when 'x'      then {16, spec.sharp ? "0x" : ""}
                     when 'X'      then {16, spec.sharp ? "0X" : ""}
                     else               return bad_verb(io, n, verb)
                     end
      digits = value.abs.to_s(base)
      digits = digits.upcase if verb == 'X'
      sign = value < 0 ? "-" : spec.plus ? "+" : spec.space ? " " : ""
      if precision = spec.precision
        digits = "" if precision == 0 && value == 0
        digits = digits.rjust(precision, '0')
      elsif spec.zero && (w = spec.width)
        digits = digits.rjust(w - sign.size - prefix.size, '0')
      end
      digits = digits.lchop('0').rjust(1, '0') if prefix == "0" && digits.starts_with?('0')
      pad(io, sign + prefix + digits, spec, false)
    end

    private def self.rune(value : Int64) : Char
      value.in?(0..0x10FFFF) && !value.in?(0xD800..0xDFFF) ? value.chr : '\uFFFD'
    end

    private def self.format_float(io : IO, f : Float64, verb : Char, spec : Spec) : Nil
      text = case verb
             when 'v', 'g', 'G'
               g = format_g(f.abs, spec.precision)
               verb == 'G' ? g.upcase : g
             when 'f', 'F', 'e', 'E'
               f.abs.nan? || f.abs.infinite? ? special(f) : sprintf_c(f.abs, verb, spec.precision || 6)
             else
               return bad_verb(io, f, verb)
             end
      text = text.sub("INF", "Inf").sub("NAN", "NaN")
      sign = f.nan? ? (spec.plus ? "+" : spec.space ? " " : "") : (f < 0 || (f == 0 && f.sign_bit < 0)) ? "-" : spec.plus ? "+" : spec.space ? " " : ""
      if spec.zero && (w = spec.width) && !f.nan? && !f.infinite? && w > sign.size + text.size
        io << sign << "0" * (w - sign.size - text.size) << text
      else
        pad(io, sign + text, spec, false)
      end
    end

    private def self.special(f : Float64) : String
      f.nan? ? "NaN" : "Inf"
    end

    private def self.sprintf_c(f : Float64, verb : Char, precision : Int32) : String
      verb = 'f' if verb == 'F'
      "%.#{precision}#{verb}" % f
    end

    # Returns the non-negative *f* in Go's `%g` notation; shortest representation when *precision* is nil.
    private def self.format_g(f : Float64, precision : Int32?) : String
      return special(f) if f.nan? || f.infinite?
      digits, point = decimal_digits(f, precision)
      eprec = if precision
                p = Math.max(precision, 1)
                p > digits.size && digits.size >= point ? digits.size : p
              else
                6
              end
      exp = point - 1
      if exp < -4 || exp >= eprec
        mantissa = digits.size > 1 ? "#{digits[0]}.#{digits[1..]}" : digits
        "#{mantissa}e#{exp < 0 ? '-' : '+'}#{exp.abs.to_s.rjust(2, '0')}"
      elsif point <= 0
        "0." + "0" * -point + digits
      elsif point >= digits.size
        digits + "0" * (point - digits.size)
      else
        "#{digits[0, point]}.#{digits[point..]}"
      end
    end

    # Returns the significant digits of the non-negative *f* without trailing zeros and the
    # position of the decimal point, shortest when *precision* is nil.
    private def self.decimal_digits(f : Float64, precision : Int32?) : {String, Int32}
      return {"0", 1} if f == 0
      text = precision ? "%.#{Math.max(precision, 1) - 1}e" % f : f.to_s
      mantissa, _, exponent = text.partition(/e/i)
      int_part, _, frac_part = mantissa.partition('.')
      frac_part = "" if frac_part == "0" && !precision
      digits = int_part + frac_part
      point = int_part.size + (exponent.empty? ? 0 : exponent.to_i)
      stripped = digits.lchop('0')
      point -= digits.size - stripped.size
      stripped = stripped.rstrip('0')
      {stripped.empty? ? "0" : stripped, point}
    end

    private def self.number(chars : Array(Char), i : Int32) : {Int32?, Int32}
      start = i
      n = 0
      while i < chars.size && chars[i].ascii_number?
        n = n * 10 + chars[i].to_i
        i += 1
      end
      {i > start ? n : nil, i}
    end
  end
end
