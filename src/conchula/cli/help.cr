module Conchula::CLI
  # Help output in kong's compact layout.
  class Help
    COLUMN_PADDING = 4
    INDENT         = 4

    @lines = [] of String

    def initialize(@app : App, @width : Int32)
    end

    # Returns the help of *command*, or the app's when nil, one line per element.
    def render(command : Command?) : Array(String)
      @lines.clear
      if command
        print("", "Usage: #{@app.name} #{command.summary}")
        print_detail(command)
      else
        print("", "Usage: #{@app.name} <command> [flags]")
        print_app
      end
      @lines.dup
    end

    private def print(indent : String, text : String) : Nil
      @lines << (indent + text).rstrip(' ')
    end

    private def wrap(indent : String, width : Int32, text : String) : Nil
      CLI.doc_text(text.strip, width).join("\n").strip.split('\n').each { |l| print(indent, l) }
    end

    private def print_app : Nil
      print("", "")
      wrap("", @width, @app.description)
      write_flags([@app.global_flags])
      print("", "")
      print("", "Commands:")
      rows = @app.commands.reject(&.hidden?).map { |c| {c.name, c.help} }
      write_two_columns("  ", @width - 2, rows)
      print("", "")
      print("", %(Run "#{@app.name} <command> --help" for more information on a command.))
    end

    private def print_detail(command : Command) : Nil
      unless command.help.empty?
        print("", "")
        wrap("", @width, command.help)
      end
      unless command.args.empty?
        print("", "")
        print("", "Arguments:")
        write_two_columns("  ", @width - 2, command.args.map { |a| {a.summary, CLI.value_help(a.help, a.envs)} })
      end
      chain = [command]
      while parent = chain.first.parent
        chain.unshift(parent)
      end
      write_flags([@app.global_flags] + chain.map(&.flags).reject(&.empty?))
      subcommands = command.commands.reject(&.hidden?)
      unless subcommands.empty?
        print("", "")
        print("", "Commands:")
        write_two_columns("  ", @width - 2, subcommands.map { |c| {c.path, c.help} })
      end
    end

    private def write_flags(levels : Array(Array(Flag))) : Nil
      groups = [] of String
      by_group = Hash(String, Array(Array(Flag))).new { |h, k| h[k] = [] of Array(Flag) }
      levels.each do |flags|
        level = Hash(String, Array(Flag)).new { |h, k| h[k] = [] of Flag }
        flags.each do |flag|
          key = flag.group || ""
          groups << key if !key.empty? && !groups.includes?(key)
          level[key] << flag
        end
        level.each { |k, v| by_group[k] << v }
      end
      sections = [] of {String, Array(Array(Flag))}
      sections << {"Flags:", by_group[""]} if by_group.has_key?("")
      groups.each { |g| sections << {g, by_group[g]} }
      sections.each do |(title, group_levels)|
        print("", "")
        wrap("", @width, title)
        write_flag_rows(group_levels)
      end
    end

    private def write_flag_rows(levels : Array(Array(Flag))) : Nil
      have_short = levels.any?(&.any?(&.short))
      rows = [] of {String, String}
      levels.each_with_index do |flags, i|
        rows << {"", ""} if i > 0
        flags.each do |flag|
          next if flag.hidden?
          rows << {CLI.format_flag(have_short, flag), CLI.value_help(flag.help, flag.envs)}
        end
      end
      write_two_columns("  ", @width - 2, rows)
    end

    private def write_two_columns(indent : String, width : Int32, rows : Array({String, String})) : Nil
      max_left = Math.max(30, 375 * width // 1000)
      left_size = 0
      rows.each do |(left, _)|
        c = left.bytesize
        left_size = c if c > left_size && c < max_left
      end
      offset = " " * (left_size + COLUMN_PADDING)
      rows.each do |(left, help)|
        lines = CLI.doc_text(help, width - left_size - COLUMN_PADDING)
        lines = [""] if lines.empty?
        line = left + " " * Math.max(0, left_size - left.size)
        if left.bytesize < max_left
          line += " " * COLUMN_PADDING + lines.shift
        end
        print(indent, line)
        lines.each { |l| print(indent, offset + l) }
      end
    end
  end

  # Returns *help* followed by its environment variables, as kong shows them.
  def self.value_help(help : String, envs : Array(String)) : String
    return help if envs.empty?
    suffix = "(" + envs.join(", ") { |e| "$#{e}" } + ")"
    if help.ends_with?('.')
      help[0...-1] + " " + suffix + "."
    elsif help.empty?
      suffix
    else
      help + " " + suffix
    end
  end

  # Returns the left column of a flag's help row, such as `-s, --separator=","`.
  def self.format_flag(have_short : Bool, flag : Flag) : String
    short = if s = flag.short
              "-#{s}, "
            elsif have_short
              "    "
            else
              ""
            end
    name = flag.bool? && flag.negatable? ? "[no-]#{flag.name}" : flag.name
    text = "#{short}--#{name}"
    text += "=#{placeholder(flag)}" unless flag.bool?
    text
  end

  private def self.placeholder(flag : Flag) : String
    tail = flag.kind.slice? && flag.type_name.nil? ? ",..." : ""
    if default = flag.default
      return (flag.kind.string? ? go_quote(default) : default) + tail
    end
    if (type_name = flag.type_name) || !flag.kind.slice?
      return (type_name || flag.kind.type_name).upcase + tail
    end
    flag.name.upcase + tail
  end

  # Returns *text* formatted like Go's `go/doc.ToText` at *width* code points: paragraphs wrapped with
  # balanced line breaks and separated by a blank line. A negative *width* means no limit.
  def self.doc_text(text : String, width : Int32) : Array(String)
    width = 80 if width == 0
    lines = [] of String
    paragraphs = text.split(/\n[ \t]*\n/).map(&.strip).reject(&.empty?)
    paragraphs.each_with_index do |para, pi|
      lines << "" if pi > 0
      words = para.split(/\s+/, remove_empty: true)
      seq = width < 0 || words.empty? ? [0, words.size] : wrap_words(words, width)
      (0...seq.size - 1).each do |i|
        lines << words[seq[i]...seq[i + 1]].join(' ')
      end
    end
    lines
  end

  # Returns the indices where lines start and end for an optimal wrap of *words* at *max*
  # (port of `go/doc/comment` `wrap`, Hirschberg–Larmore least-weight subsequence).
  def self.wrap_words(words : Array(String), max : Int32) : Array(Int32)
    n = words.size
    total = Array(Int32).new(n + 1, 0)
    words.each_with_index { |w, i| total[i + 1] = total[i] + w.size + 1 }

    f = [{0_i64, 0_i64}]
    weight = ->(i : Int32, j : Int32) do
      len = total[j] - 1 - total[i]
      if j == n && len <= max
        {0_i64, 0_i64}
      else
        last = words[j - 1]
        p = last.ends_with?('.') || last.ends_with?(',') || last.ends_with?(':') || last.ends_with?(';') ? 0_i64 : 64_i64
        v = (max - len).to_i64 * (max - len).to_i64
        len > max ? {v, p} : {0_i64, v + p}
      end
    end
    g = ->(i : Int32, j : Int32) do
      a = f[i]
      b = weight.call(i, j)
      {a[0] + b[0], a[1] + b[1]}
    end
    bridge = ->(a : Int32, b : Int32, c : Int32) do
      found = (0...(n + 1 - c)).bsearch { |k| (g.call(a, k + c) <=> g.call(b, k + c)) > 0 }
      k = c + (found || (n + 1 - c))
      k > n ? true : (g.call(c, k) <=> g.call(b, k)) <= 0
    end

    d = [0]
    bestleft = [-1]
    (1...n).each do |m|
      f << g.call(d[0], m)
      bestleft << d[0]
      while d.size > 1 && (g.call(d[1], m + 1) <=> g.call(d[0], m + 1)) <= 0
        d.shift
      end
      while d.size > 1 && bridge.call(d[-2], d[-1], m)
        d.pop
      end
      if (g.call(m, n) <=> g.call(d[-1], n)) < 0
        d << m
        if d.size == 2 && (g.call(d[1], m + 1) <=> g.call(d[0], m + 1)) <= 0
          d.shift
        end
      end
    end
    bestleft << d[0]

    seq = [] of Int32
    m = n
    while m > 0
      seq << m
      m = bestleft[m]
    end
    seq << 0
    seq.reverse
  end
end
