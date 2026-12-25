module Conchula
  CLI.declare Log, "Log messages to output", cli_only: %w[format structured] do
    arg("text", :strings, "Text to log")
    flag("file", :string, "Log to file", short: 'o')
    flag("format", :bool, "Format message using printf", short: 'f')
    flag("formatter", :string, "The log formatter to use", default: "text", choices: %w(json logfmt text))
    flag("level", :string, "The log level to use", short: 'l', default: "none", choices: %w(none debug info warn error fatal))
    flag("prefix", :string, "Prefix to print before the message")
    flag("structured", :bool, "Use structured logging", short: 's')
    flag("time", :string, "The time format to use (kitchen, layout, ansic, rfc822, etc...)", short: 't', default: "")
    flag("min-level", :string, "Minimal level to show", default: "", env: "CONCHULA_LOG_LEVEL")
    styles("level.", {"bold" => "true"})
    styles("time.")
    styles("prefix.", {"bold" => "true", "faint" => "true"})
    styles("message.")
    styles("key.", {"faint" => "true"})
    styles("value.")
    styles("separator.", {"faint" => "true"})
    xor("format", "structured")

    # Writes a log line with *message* and *fields* to standard error, or appends it to *file*.
    #
    # ```
    # Conchula.log("Deployed", {env: "prod", took: 3.seconds}, level: :info)
    # ```
    #
    # *fields* is a named tuple, a hash or a list of pairs. A line whose *level* is below *min_level* is dropped.
    # The `fatal` level does not end the program. Raises `Error` when *file* cannot be opened or *min_level* is
    # not a level.
    def log(message : String, fields = NamedTuple.new) : Nil
      pairs = [] of {String, String}
      fields.each { |key, value| pairs << {key.to_s, value.to_s} }
      Commands::Log.write(message, pairs, settings)
      nil
    end
  end
end

module Conchula::Commands
  # `conchula log`: writes a leveled log line in text, JSON or logfmt format.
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

    private NO_FIELDS = [] of {String, String}

    # Styles of the parts of a text log line.
    private record Styles,
      level : Style?, timestamp : Style, prefix : Style, message : Style,
      key : Style, value : Style, separator : Style

    # One field of a record: a reserved key (`time`, `level`, `prefix`, `msg`) or a user key.
    private record Field, key : String, value : String, reserved : Bool = false

    def self.run(v : CLI::Values) : Nil
      text = v.strings("text")
      first, rest = text[0]? || "", text[1..]? || [] of String
      settings = Settings.new(v)
      written = if v.bool("format")
                  write(GoFmt.sprintf(first, rest), NO_FIELDS, settings)
                elsif v.bool("structured")
                  write(first, rest.each_slice(2).map { |pair| {pair[0], pair[1]? || MISSING_VALUE} }.to_a, settings)
                else
                  write(text.join(' '), NO_FIELDS, settings)
                end
      raise Exit.new(1) if written && settings.level == "fatal"
    end

    # Writes one line and returns whether the level reached the minimum level.
    def self.write(message : String, args : Array({String, String}), settings : Settings) : Bool
      level = settings.level
      min = settings.min_level
      unless min.empty?
        min_level = LEVELS[min.downcase]? || raise Error.new("invalid level: #{GoFmt.quote(min)}")
        return false if (LEVELS[level]? || Int32::MAX) < min_level
      end

      profile = Ansi::Profile.detect(Conchula.stderr, Conchula.context.env)
      format = settings.time
      time_format = GoTime::LAYOUTS[format.downcase]? || format
      fields = record(message, args, settings, format.empty? ? nil : time_format)
      line = case settings.formatter
             when "json"   then json(fields)
             when "logfmt" then logfmt(fields)
             else               text(fields, styles(settings))
             end
      line = profile.convert(line)

      if path = settings.file.presence
        begin
          File.open(Conchula.context.path(path), "a", perm: 0o777) { |f| f.print(line) }
        rescue ex : File::Error
          raise Error.new("error opening file: open #{path}: #{Conchula.reason(ex)}")
        end
      else
        Conchula.stderr.print(line)
        Conchula.stderr.flush
      end
      true
    end

    private def self.record(message : String, args : Array({String, String}), settings : Settings,
                            time_format : String?) : Array(Field)
      level = settings.level
      fields = [] of Field
      fields << Field.new("time", GoTime.format(Time.local, time_format), true) if time_format
      fields << Field.new("level", level, true) if LEVELS.has_key?(level)
      prefix = settings.prefix
      fields << Field.new("prefix", prefix, true) unless prefix.empty?
      fields << Field.new("msg", message, true) unless message.empty?
      args.each { |key, value| fields << Field.new(key, value) }
      fields
    end

    private def self.styles(settings : Settings) : Styles
      level_style = if color = LEVEL_COLORS[settings.level]?
                      s = settings.level_style.inline
                      s.foreground ? s : s.foreground(Color.indexed(color))
                    end
      Styles.new(
        level: level_style,
        timestamp: settings.time_style.inline,
        prefix: settings.prefix_style.inline,
        message: settings.message_style.inline,
        key: settings.key_style.inline,
        value: settings.value_style.inline,
        separator: settings.separator_style.inline,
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

    private def self.needs_quoting?(s : String) : Bool
      s.each_char.any? do |c|
        c == '"' || c == '=' || c.whitespace? || !GoUnicode.print?(c) || c == Char::REPLACEMENT
      end
    end

    # Escapes like charm log's `escapeStringForOutput`.
    private def self.escape(str : String, quotes : Bool) : String
      return str unless str.each_char.any? { |c| !GoUnicode.print?(c) || c == '"' }
      String.build do |io|
        str.each_char do |c|
          if quotes && c == '"'
            io << %q(\")
          elsif GoUnicode.print?(c)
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
