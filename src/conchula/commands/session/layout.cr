module Conchula::Commands::Session
  # Reads layouts such as `row(log, box(menu, title="Deploy"):40%:20..60, gap=1)`.
  #
  # `row`, `column` and `stack` hold panes and other layouts; `box` draws a border around one. A size after `:` is a
  # number of cells, a percentage or `Nfr` for a weighted share of the rest, which is the default. `MIN..MAX` after a
  # second `:` limits the size to that many cells; either number may be left out.
  #
  # Options follow the panes: `border=NAME`, `title="TEXT"` and `padding="TOP RIGHT BOTTOM LEFT"` on `box`, `row` and
  # `column`, and `gap=CELLS` on `row` and `column`, which replaces the divider line with blank cells.
  # `titles=rows` on `stack` gives each title its own row instead of a tab.
  module Layout
    # Returns the layout *text* describes, with a `Slot` for each pane.
    #
    # Raises `Conchula::Error` when *text* is no layout.
    def self.parse(text : String) : TUI::Node
      text = "log" if text.strip.empty?
      parser = Parser.new(text)
      node = parser.node
      parser.finish
      names = [] of String
      node.each_leaf do |l|
        raise Error.new("layout: pane #{l.name} appears twice") if names.includes?(l.name)
        names << l.name
      end
      node
    end

    # :nodoc:
    class Parser
      # The containers and the options each takes.
      OPTIONS = {
        "row"    => %w(border title padding gap),
        "column" => %w(border title padding gap),
        "stack"  => %w(titles),
        "box"    => %w(border title padding),
      }

      # The largest number an option or limit takes.
      MAX_CELLS = 9999

      @pos = 0

      def initialize(@text : String)
      end

      def node : TUI::Node
        skip
        name = word
        raise error("expected a pane name or #{OPTIONS.keys.join(", ")}") if name.empty?
        skip
        result = peek == '(' && OPTIONS.has_key?(name) ? container(name) : TUI::Leaf.new(name, Slot.new(name))
        skip
        if peek == ':'
          @pos += 1
          result.size = size
        end
        result
      end

      def finish : Nil
        skip
        raise error("unexpected #{peek}") if @pos < @text.size
      end

      # Reads the panes and options in the parentheses after *name*.
      private def container(name : String) : TUI::Node
        @pos += 1
        children = [] of TUI::Node
        seen = [] of String
        border = name == "box" ? Border::ROUNDED : Border::NONE
        title = ""
        title_at = 0
        padding = {0, 0, 0, 0}
        gap = nil.as(Int32?)
        titles = TUI::Stack::Titles::Tabs
        loop do
          skip
          start = @pos
          key = word
          skip
          if key.empty? || peek != '='
            @pos = start
            raise error("expected an option, as panes come before options") unless seen.empty?
            raise error("box holds a single pane or layout") if name == "box" && children.size == 1
            children << node
          else
            raise error("expected a pane before #{key}=", start) if children.empty?
            check_option(name, key, seen, start)
            seen << key
            @pos += 1
            skip
            at = @pos
            text = value(key)
            case key
            when "border"  then border = named_border(text, at)
            when "title"   then title, title_at = title_text(text, at), start
            when "padding" then padding = sides(text, at)
            when "titles"  then titles = titles_named(text, at)
            when "gap"     then gap = cells(text) || raise error("gap takes a number of cells up to #{MAX_CELLS}", at)
            end
          end
          skip
          break unless peek == ','
          @pos += 1
        end
        expect(')')
        return TUI::Stack.new(children, titles: titles) if name == "stack"
        raise error("title needs a border", title_at) if border.none? && seen.includes?("title")

        axis = name == "column" ? TUI::Axis::Column : TUI::Axis::Row
        split = TUI::Split.new(axis, children, frame: border, gap: gap, padding: padding)
        split.heading = title
        split
      end

      private def check_option(name : String, key : String, seen : Array(String), at : Int32) : Nil
        known = OPTIONS[name]
        unless known.includes?(key)
          raise error("unknown option #{key}, as #{name} takes #{known.join(", ")}", at)
        end
        raise error("#{key} is given twice", at) if seen.includes?(key)
      end

      # Reads an option's value: quoted, or bare up to a comma, parenthesis or space.
      private def value(key : String) : String
        start = @pos
        if (quote = peek) && quote.in?('"', '\'')
          stop = @text.index(quote, start + 1) || raise error("unclosed quote", start)
          @pos = stop + 1
          return @text[start + 1...stop]
        end
        while (c = peek) && !c.whitespace? && !c.in?(',', ')')
          @pos += 1
        end
        raise error("expected a value for #{key}", start) if @pos == start
        @text[start...@pos]
      end

      private def titles_named(text : String, at : Int32) : TUI::Stack::Titles
        case text
        when "tabs" then TUI::Stack::Titles::Tabs
        when "rows" then TUI::Stack::Titles::Rows
        else             raise error("titles takes tabs, rows", at)
        end
      end

      private def named_border(text : String, at : Int32) : Border
        Border::NAMED[text]? || raise error("border takes #{Border::NAMED.keys.join(", ")}", at)
      end

      private def title_text(text : String, at : Int32) : String
        raise error("title takes a single line of plain text", at) if text.each_char.any?(&.control?)
        text
      end

      # Reads *text* as one, two or four numbers, as `--padding` does.
      private def sides(text : String, at : Int32) : {Int32, Int32, Int32, Int32}
        n = text.split.compact_map { |part| cells(part) }
        if n.size == text.split.size
          case n.size
          when 1 then return {n[0], n[0], n[0], n[0]}
          when 2 then return {n[0], n[1], n[0], n[1]}
          when 4 then return {n[0], n[1], n[2], n[3]}
          end
        end
        raise error("padding takes 1, 2 or 4 numbers of cells up to #{MAX_CELLS}", at)
      end

      private def cells(text : String) : Int32?
        return if text.empty? || !text.each_char.all?(&.ascii_number?)
        text.to_i?.try { |n| n if n <= MAX_CELLS }
      end

      # Reads a size and the limits that may follow it.
      private def size : TUI::Size
        share = length
        skip
        return share unless peek == ':'
        @pos += 1
        skip
        start = @pos
        min = limit
        raise error("expected limits such as 20..60", start) unless @text[@pos, 2]? == ".."
        @pos += 2
        max = limit
        raise error("expected limits such as 20..60", start) unless min || max
        raise error("the limit #{min}..#{max} ends below its start", start) if min && max && min > max
        TUI::Size.new(share.kind, share.value, min: min || 0, max: max)
      end

      private def limit : Int32?
        start = @pos
        while peek.try(&.ascii_number?)
          @pos += 1
        end
        return if @pos == start
        cells(@text[start...@pos]) || raise error("a limit is at most #{MAX_CELLS} cells", start)
      end

      private def length : TUI::Size
        skip
        start = @pos
        while (c = peek) && (c.ascii_number? || c == '.')
          @pos += 1
        end
        number = @text[start...@pos].to_f? || raise error("expected a size")
        if peek == '%'
          @pos += 1
          TUI::Size.ratio(number / 100)
        elsif @text[@pos, 2]? == "fr"
          @pos += 2
          TUI::Size.fill(number)
        else
          raise error("the size is too large", start) if number > Int32::MAX
          TUI::Size.cells(number.to_i)
        end
      end

      private def word : String
        start = @pos
        while (c = peek) && (c.ascii_alphanumeric? || c.in?('-', '_'))
          @pos += 1
        end
        @text[start...@pos]
      end

      private def expect(c : Char) : Nil
        raise error("expected #{c}") unless peek == c
        @pos += 1
      end

      private def skip : Nil
        while peek.try(&.whitespace?)
          @pos += 1
        end
      end

      private def peek : Char?
        @text[@pos]?
      end

      private def error(message : String, at : Int32 = @pos) : Error
        Error.new("layout: #{message} at #{at + 1} in #{@text.inspect}")
      end
    end
  end
end
