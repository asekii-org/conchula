module Gum
  # Go's `fmt.Sprintf` for string arguments, including its error notations.
  module GoFmt
    # Returns *format* with each verb replaced by the next of *args*.
    #
    # Verbs that do not apply to strings print as `%!d(string=x)`; missing
    # arguments as `%!s(MISSING)`; leftover ones as `%!(EXTRA string=x)`.
    def self.sprintf(format : String, args : Array(String)) : String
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
            when '0' then zero = !minus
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
          arg = args[used]
          used += 1
          text = case verb
                 when 's', 'v' then precision ? arg[0, Math.min(precision, arg.size)] : arg
                 when 'q'      then sharp && !arg.includes?('`') ? "`#{arg}`" : CLI.go_quote(arg)
                 when 'x', 'X' then hex(arg, verb == 'X', sharp, space)
                 when 'T'      then "string"
                 else
                   io << "%!" << verb << "(string=" << arg << ')'
                   next
                 end
          w = width || 0
          pad = w - text.size
          if pad <= 0
            io << text
          elsif minus
            io << text << " " * pad
          else
            io << (zero ? "0" : " ") * pad << text
          end
        end
        if used < args.size
          io << "%!(EXTRA "
          args[used..].each_with_index do |a, k|
            io << ", " if k > 0
            io << "string=" << a
          end
          io << ')'
        end
      end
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

    private def self.hex(s : String, upper : Bool, sharp : Bool, space : Bool) : String
      digits = upper ? "0123456789ABCDEF" : "0123456789abcdef"
      String.build do |io|
        s.each_byte.with_index do |b, k|
          io << ' ' if space && k > 0
          io << (upper ? "0X" : "0x") if sharp && (space || k == 0)
          io << digits[b >> 4] << digits[b & 0xF]
        end
      end
    end
  end
end
