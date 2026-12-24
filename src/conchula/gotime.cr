module Conchula
  # Go's reference-time layouts (`2006-01-02 15:04:05`) for formatting times.
  module GoTime
    LAYOUTS = {
      "layout"      => "01/02 03:04:05PM '06 -0700",
      "ansic"       => "Mon Jan _2 15:04:05 2006",
      "unixdate"    => "Mon Jan _2 15:04:05 MST 2006",
      "rubydate"    => "Mon Jan 02 15:04:05 -0700 2006",
      "rfc822"      => "02 Jan 06 15:04 MST",
      "rfc822z"     => "02 Jan 06 15:04 -0700",
      "rfc850"      => "Monday, 02-Jan-06 15:04:05 MST",
      "rfc1123"     => "Mon, 02 Jan 2006 15:04:05 MST",
      "rfc1123z"    => "Mon, 02 Jan 2006 15:04:05 -0700",
      "rfc3339"     => "2006-01-02T15:04:05Z07:00",
      "rfc3339nano" => "2006-01-02T15:04:05.999999999Z07:00",
      "kitchen"     => "3:04PM",
      "stamp"       => "Jan _2 15:04:05",
      "stampmilli"  => "Jan _2 15:04:05.000",
      "stampmicro"  => "Jan _2 15:04:05.000000",
      "stampnano"   => "Jan _2 15:04:05.000000000",
      "datetime"    => "2006-01-02 15:04:05",
      "dateonly"    => "2006-01-02",
      "timeonly"    => "15:04:05",
    }

    MONTHS = %w(January February March April May June July August September October November December)
    DAYS   = %w(Sunday Monday Tuesday Wednesday Thursday Friday Saturday)

    # Tokens of a layout, longest first so prefixes do not shadow them.
    TOKENS = %w(January Monday Jan Mon MST 2006 Z07:00:00 -07:00:00 Z070000 -070000 Z07:00 -07:00 Z0700 -0700 Z07 -07
      __2 _2 002 01 02 03 04 05 06 15 PM pm 1 2 3 4 5)

    # Returns *time* formatted with the Go *layout*.
    def self.format(time : Time, layout : String) : String
      String.build do |io|
        i = 0
        while i < layout.size
          if (frac = fraction_at(layout, i))
            sep, digits, trim = frac
            write_fraction(io, time, sep, digits, trim)
            i += 1 + digits
            next
          end
          token = TOKENS.find { |t| layout[i..].starts_with?(t) && !(t == "Jan" && layout[i..].starts_with?("January")) && !(t == "Mon" && layout[i..].starts_with?("Monday")) }
          if token && !(token == "1" || token == "2" || token == "3" || token == "4" || token == "5") || (token && single_digit_ok?(layout, i))
            write_token(io, time, token.not_nil!)
            i += token.not_nil!.size
          else
            io << layout[i]
            i += 1
          end
        end
      end
    end

    private def self.single_digit_ok?(layout : String, i : Int32) : Bool
      true
    end

    # Returns `{separator, digit count, trim zeros}` for a `.000`/`.999` fraction at *i*.
    private def self.fraction_at(layout : String, i : Int32) : {Char, Int32, Bool}?
      c = layout[i]
      return nil unless c == '.' || c == ','
      j = i + 1
      return nil unless j < layout.size && (layout[j] == '0' || layout[j] == '9')
      digit = layout[j]
      while j < layout.size && layout[j] == digit
        j += 1
      end
      return nil if j < layout.size && layout[j].ascii_number?
      {c, j - i - 1, digit == '9'}
    end

    private def self.write_fraction(io : IO, time : Time, sep : Char, digits : Int32, trim : Bool) : Nil
      ns = time.nanosecond.to_s.rjust(9, '0')[0, Math.min(digits, 9)]
      if trim
        ns = ns.rstrip('0')
        return if ns.empty?
      end
      io << sep << ns
    end

    private def self.write_token(io : IO, t : Time, token : String) : Nil
      case token
      when "January" then io << MONTHS[t.month - 1]
      when "Jan"     then io << MONTHS[t.month - 1][0, 3]
      when "Monday"  then io << DAYS[t.day_of_week.value % 7]
      when "Mon"     then io << DAYS[t.day_of_week.value % 7][0, 3]
      when "MST"     then io << zone_name(t)
      when "2006"    then io << t.year.to_s.rjust(4, '0')
      when "06"      then io << (t.year % 100).to_s.rjust(2, '0')
      when "01"      then io << t.month.to_s.rjust(2, '0')
      when "1"       then io << t.month
      when "02"      then io << t.day.to_s.rjust(2, '0')
      when "2"       then io << t.day
      when "_2"      then io << t.day.to_s.rjust(2, ' ')
      when "__2"     then io << t.day_of_year.to_s.rjust(3, ' ')
      when "002"     then io << t.day_of_year.to_s.rjust(3, '0')
      when "15"      then io << t.hour.to_s.rjust(2, '0')
      when "3"       then io << hour12(t)
      when "03"      then io << hour12(t).to_s.rjust(2, '0')
      when "04"      then io << t.minute.to_s.rjust(2, '0')
      when "4"       then io << t.minute
      when "05"      then io << t.second.to_s.rjust(2, '0')
      when "5"       then io << t.second
      when "PM"      then io << (t.hour >= 12 ? "PM" : "AM")
      when "pm"      then io << (t.hour >= 12 ? "pm" : "am")
      else                write_zone(io, t, token)
      end
    end

    private def self.hour12(t : Time) : Int32
      h = t.hour % 12
      h == 0 ? 12 : h
    end

    private def self.zone_name(t : Time) : String
      name = t.zone.name
      return name unless name.empty? || name.starts_with?('+') || name.starts_with?('-')
      offset = t.offset // 60
      sign = offset < 0 ? '-' : '+'
      offset = offset.abs
      h = offset // 60
      m = offset % 60
      m == 0 ? "#{sign}#{h.to_s.rjust(2, '0')}" : "#{sign}#{h.to_s.rjust(2, '0')}#{m.to_s.rjust(2, '0')}"
    end

    private def self.write_zone(io : IO, t : Time, token : String) : Nil
      offset = t.offset
      if token.starts_with?('Z') && offset == 0
        io << 'Z'
        return
      end
      sign = offset < 0 ? '-' : '+'
      offset = offset.abs
      h = (offset // 3600).to_s.rjust(2, '0')
      m = ((offset % 3600) // 60).to_s.rjust(2, '0')
      s = (offset % 60).to_s.rjust(2, '0')
      body = token.lchop('Z').lchop('-')
      io << sign
      case body
      when "07"       then io << h
      when "0700"     then io << h << m
      when "07:00"    then io << h << ':' << m
      when "070000"   then io << h << m << s
      when "07:00:00" then io << h << ':' << m << ':' << s
      end
    end
  end
end
