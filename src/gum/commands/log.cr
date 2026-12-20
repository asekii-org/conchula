module Gum::Commands
  # `gum log`: writes a leveled log line in text, JSON or logfmt format.
  module Log
    LEVELS = {
      "debug" => -4,
      "info"  => 0,
      "warn"  => 4,
      "error" => 8,
      "fatal" => 12,
    }

    LEVEL_COLORS = {"debug" => 63, "info" => 86, "warn" => 192, "error" => 204, "fatal" => 134}

    MISSING_VALUE = "missing value"

    # Styles of the parts of a text log line.
    private record Styles,
      level : Style?, timestamp : Style, prefix : Style, message : Style,
      key : Style, value : Style, separator : Style

    # One field of a record: a reserved key (`time`, `level`, `prefix`, `msg`) or a user key.
    private record Field, key : String, value : String, reserved : Bool = false

    def self.run(v : CLI::Values) : Nil
      level = v.string("level")
      min = v.string("min-level")
      unless min.empty?
        min_level = LEVELS[min.downcase]? || raise Error.new("invalid level: #{CLI.go_quote(min)}")
        return if (LEVELS[level]? || Int32::MAX) < min_level
      end

      profile = Ansi::Profile.detect(STDERR, ENV.to_h)
      format = v.string("time")
      time_format = GoTime::LAYOUTS[format.downcase]? || format
      fields = record(v, level, format.empty? ? nil : time_format)
      line = case v.string("formatter")
             when "json"   then json(fields)
             when "logfmt" then logfmt(fields)
             else               text(fields, styles(v, level))
             end
      line = profile.convert(line)

      if (path = v.string("file")).presence
        begin
          File.open(path, "a", perm: 0o777) { |f| f.print(line) }
        rescue ex : File::Error
          raise Error.new("error opening file: open #{path}: #{ex.os_error.try(&.message.try(&.downcase)) || ex.message}")
        end
      else
        STDERR.print(line)
        STDERR.flush
      end
      raise Exit.new(1) if level == "fatal"
    end

    private def self.record(v : CLI::Values, level : String, time_format : String?) : Array(Field)
      text = v.strings("text")
      message, args = if v.bool("format")
                        {GoFmt.sprintf(text[0]? || "", text[1..]? || [] of String), [] of String}
                      elsif v.bool("structured")
                        {text[0]? || "", text[1..]? || [] of String}
                      else
                        {text.join(' '), [] of String}
                      end

      fields = [] of Field
      fields << Field.new("time", GoTime.format(Time.local, time_format), true) if time_format
      fields << Field.new("level", level, true) if LEVELS.has_key?(level)
      prefix = v.string("prefix")
      fields << Field.new("prefix", prefix, true) unless prefix.empty?
      fields << Field.new("msg", message, true) unless message.empty?
      args.each_slice(2) do |pair|
        fields << Field.new(pair[0], pair[1]? || MISSING_VALUE)
      end
      fields
    end

    private def self.styles(v : CLI::Values, level : String) : Styles
      level_style = if color = LEVEL_COLORS[level]?
                      s = v.style("level.").inline
                      s.foreground ? s : s.foreground(Color.indexed(color))
                    end
      Styles.new(
        level: level_style,
        timestamp: v.style("time.").inline,
        prefix: v.style("prefix.").inline,
        message: v.style("message.").inline,
        key: v.style("key.").inline,
        value: v.style("value.").inline,
        separator: v.style("separator.").inline,
      )
    end

    # Port of charm log's text formatter.
    private def self.text(fields : Array(Field), st : Styles) : String
      String.build do |io|
        fields.each_with_index do |f, i|
          first = i == 0
          more = i < fields.size - 1
          if f.reserved
            rendered = case f.key
                       when "time"   then st.timestamp.render(f.value)
                       when "level"  then st.level.not_nil!.render(f.value.upcase)
                       when "prefix" then st.prefix.render(f.value + ":")
                       else               st.message.render(f.value)
                       end
            next if f.key == "level" && rendered.empty?
            io << ' ' unless first
            io << rendered
            next
          end

          next if f.key.empty?
          sep = st.separator.render("=")
          key = st.key.render(f.key)
          val = f.value
          raw = val.empty?
          val = %("") if raw
          if val.includes?('\n')
            io << "\n  " << key << sep << '\n'
            write_indent(io, val, st.separator.render("  │ "), more, st.value)
          elsif !raw && needs_quoting?(val)
            io << ' ' unless first
            io << key << sep << st.value.render(%("#{escape(val, true)}"))
          else
            io << ' ' unless first
            io << key << sep << st.value.render(val)
          end
        end
        io << '\n'
      end
    end

    private def self.write_indent(io : IO, str : String, indent : String, newline : Bool, value : Style) : Nil
      lines = str.split('\n')
      lines.each_with_index do |line, i|
        last = i == lines.size - 1
        next if last && line.empty?
        io << indent << value.render(escape(line, false))
        io << '\n' if !last || newline
      end
    end

    # Format (Cf), private-use and surrogate ranges Go's `unicode.IsPrint` rejects besides controls and spaces.
    NON_PRINTABLE = [
      0x00AD..0x00AD, 0x0600..0x0605, 0x061C..0x061C, 0x06DD..0x06DD, 0x070F..0x070F,
      0x08E2..0x08E2, 0x180E..0x180E, 0x200B..0x200F, 0x202A..0x202E, 0x2060..0x2064,
      0x2066..0x206F, 0xD800..0xF8FF, 0xFEFF..0xFEFF, 0xFFF9..0xFFFB, 0x110BD..0x110BD,
      0x1BCA0..0x1BCA3, 0x1D173..0x1D17A, 0xE0001..0xE007F, 0xF0000..0x10FFFF,
    ]

    # Go's `unicode.IsPrint`, approximated: no controls, no spaces but U+0020, no format or private-use characters.
    private def self.printable?(c : Char) : Bool
      return true if c == ' '
      return false if c.control? || c.whitespace?
      o = c.ord
      NON_PRINTABLE.none? { |r| r.includes?(o) }
    end

    private def self.needs_quoting?(s : String) : Bool
      s.each_char.any? do |c|
        c == '"' || c == '=' || c.whitespace? || !printable?(c) || c == Char::REPLACEMENT
      end
    end

    # Escapes like charm log's `escapeStringForOutput`.
    private def self.escape(str : String, quotes : Bool) : String
      return str unless str.each_char.any? { |c| !printable?(c) || c == '"' }
      String.build do |io|
        str.each_char do |c|
          if quotes && c == '"'
            io << %q(\")
          elsif printable?(c)
            io << c
          else
            case c
            when '\a' then io << %q(\a)
            when '\b' then io << %q(\b)
            when '\f' then io << %q(\f)
            when '\n' then io << %q(\n)
            when '\r' then io << %q(\r)
            when '\t' then io << %q(\t)
            when '\v' then io << %q(\v)
            else
              if c.ord < 0x20
                io << "\\x" << c.ord.to_s(16).rjust(2, '0')
              elsif c.ord < 0x10000
                io << "\\u" << c.ord.to_s(16).rjust(4, '0')
              else
                io << "\\U" << c.ord.to_s(16).rjust(8, '0')
              end
            end
          end
        end
      end
    end

    private def self.json(fields : Array(Field)) : String
      String.build do |io|
        io << '{'
        fields.each_with_index do |f, i|
          io << ',' if i > 0
          json_string(io, f.key)
          io << ':'
          json_string(io, f.value)
        end
        io << "}\n"
      end
    end

    # Writes *s* as a JSON string the way Go's encoder does without HTML escaping.
    private def self.json_string(io : IO, s : String) : Nil
      io << '"'
      s.each_char do |c|
        case c
        when '"'  then io << %q(\")
        when '\\' then io << %q(\\)
        when '\n' then io << %q(\n)
        when '\r' then io << %q(\r)
        when '\t' then io << %q(\t)
        when '\b' then io << %q(\b)
        when '\f' then io << %q(\f)
        when '\u2028', '\u2029'
          io << "\\u" << c.ord.to_s(16)
        else
          if c.ord < 0x20
            io << "\\u00" << c.ord.to_s(16).rjust(2, '0')
          else
            io << c
          end
        end
      end
      io << '"'
    end

    private def self.logfmt(fields : Array(Field)) : String
      String.build do |io|
        first = true
        fields.each do |f|
          key = f.key.each_char.reject { |c| c <= ' ' || c == '=' || c == '"' || c == Char::REPLACEMENT }.join
          next if key.empty?
          io << ' ' unless first
          first = false
          io << key << '='
          val = f.value
          if val == "null"
            io << %("null")
          elsif val.each_char.any? { |c| c <= ' ' || c == '=' || c == '"' || c == Char::REPLACEMENT }
            json_string(io, val)
          else
            io << val
          end
        end
        io << '\n'
      end
    end
  end
end
