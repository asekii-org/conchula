require "compress/gzip"

module Gum::Commands
  # `gum pager`: scrolls through text with line numbers and regex search.
  #
  # A *content* argument naming a file shows that file, gunzipped when its name ends in `.gz`. Content that
  # reads as a document (`Markdown.document?`) is rendered in the theme `GUM_FORMAT_THEME` names (`pink` by
  # default), wrapped to the pager's width and rendered again when the width changes.
  module Pager
    def self.run(v : CLI::Values) : Nil
      content = v.string("content")
      if content.empty?
        text = Stdin.read || raise Error.new("unable to read stdin")
        raise Error.new("provide some content to display") if text.empty?
        content = text.gsub(/.\x08/, "")
      elsif text = file(content)
        content = text.gsub(/.\x08/, "")
      end
      style = v.style
      viewport = Widgets::Viewport.new(style.height || 0, style.width || 0)
      viewport.style = style
      model = Model.new(viewport, content, document(content),
        show_line_numbers: v.bool("show-line-numbers"), line_number_style: v.style("line-number."),
        soft_wrap: v.bool("soft-wrap"), match_style: v.style("match."),
        match_highlight_style: v.style("match-highlight."))
      TUI::Program.new(model, timeout: v.duration("timeout"), alt_screen: true, mouse: true).run
    end

    # Returns the text of the file *path* names, gunzipped when it ends in `.gz`, or nil when *path* names no
    # file.
    #
    # Raises `Error` when the file cannot be read.
    def self.file(path : String) : String?
      return nil if path.includes?('\n') || !File.file?(path)
      text = File.open(path) do |f|
        path.ends_with?(".gz") ? Compress::Gzip::Reader.open(f, &.gets_to_end) : f.gets_to_end
      end
      text.valid_encoding? ? text : text.scrub
    rescue e : File::Error
      raise Error.new("unable to read #{path}: #{e.os_error.try(&.message.try(&.downcase)) || e.message}")
    rescue e : IO::Error | Compress::Gzip::Error
      raise Error.new("unable to read #{path}: #{path.ends_with?(".gz") ? "invalid gzip data" : e.message}")
    end

    # Returns a renderer of *content* at a given width when it reads as a document, else nil.
    def self.document(content : String) : Proc(Int32, String)?
      return nil unless Markdown.document?(content)
      styles = Markdown.styles(ENV["GUM_FORMAT_THEME"]?.presence || "pink")
      root = Markdown.parse(content)
      ->(width : Int32) { Markdown.render(root, styles, width).rstrip('\n') }
    end

    # The viewport over the content, with a search prompt.
    class Model < TUI::Model
      NAVIGATE      = Widgets::Binding.new(%w(up down), "↓↑", "navigate")
      HOME          = Widgets::Binding.new(%w(g home), "h", "home")
      END_          = Widgets::Binding.new(%w(G end), "G", "end")
      SEARCH        = Widgets::Binding.new(%w(/), "/", "search")
      ABORT         = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "abort")
      QUIT          = Widgets::Binding.new(%w(q esc), "esc", "quit")
      CONFIRM       = Widgets::Binding.new(%w(enter), "enter", "confirm")
      CANCEL_SEARCH = Widgets::Binding.new(%w(ctrl+c ctrl+d esc), "ctrl+c", "cancel")
      WRAP          = Widgets::Binding.new(%w(w), "w", "wrap")
      SCROLL        = Widgets::Binding.new(%w(left right), "←→", "scroll")
      LINE_START    = Widgets::Binding.new(%w(0), "0", "line start")
      LINE_END      = Widgets::Binding.new(%w($), "$", "line end")

      # The width of the line number gutter, `"     │ "`.
      GUTTER = 7

      # Height the help line takes back when the text is laid out again after a search step.
      HEIGHT_OFFSET = 2

      @prev_match = Widgets::Binding.new(%w(p N), "N", "previous match")
      @next_match = Widgets::Binding.new(%w(n), "n", "next match")
      @help = Widgets::Help.new
      @searching = false
      @input = Widgets::TextInput.new
      @query : Regex? = nil
      @match_index = -1
      @match_rendered = ""
      @match_string = ""
      @max_width = 0
      @rendered_width = -1
      # The content line each row of the laid-out text shows.
      @row_lines = [] of Int32
      @content : String

      # *render* returns the content laid out for a width, for content rendered as a document.
      def initialize(@viewport : Widgets::Viewport, @original : String, @render : Proc(Int32, String)?, *,
                     @show_line_numbers : Bool, @line_number_style : Style, @soft_wrap : Bool, @match_style : Style,
                     @match_highlight_style : Style)
        @content = @original
      end

      def init : TUI::Cmd?
        nil
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        case msg
        when TUI::ResizeMsg
          process_text(msg.height, msg.width)
        when TUI::KeyMsg
          return handle_key(msg)
        when TUI::MouseMsg
          @viewport.update(msg) unless @searching
          return nil
        end
        @prev_match.enabled = @next_match.enabled = !@query.nil?
        @input.update(msg)
      end

      def view : String
        return @viewport.render + "\n " + @input.view if @searching
        @viewport.render + "\n" + help_view
      end

      private def help_view : String
        keys = [NAVIGATE, QUIT, SEARCH, @next_match, @prev_match, WRAP]
        keys << SCROLL unless @soft_wrap
        @help.short_view(keys.select(&.enabled?))
      end

      private def handle_key(msg : TUI::KeyMsg) : TUI::Cmd?
        if @searching
          case msg
          when CONFIRM
            if @input.value.empty?
              search_done
            else
              @content = @original
              execute_search
              next_match
              relayout
            end
          when CANCEL_SEARCH
            search_done
          else
            return @input.update(msg)
          end
          return nil
        end
        case msg
        when HOME
          @viewport.goto_top
        when END_
          @viewport.goto_bottom
        when SEARCH
          begin_search
          return @input.focus
        when @prev_match
          prev_match
          relayout
        when @next_match
          next_match
          relayout
        when QUIT
          return TUI::QUIT
        when ABORT
          return TUI::INTERRUPT
        when WRAP
          toggle_wrap
          return nil
        when LINE_START
          @viewport.goto_line_start
        when LINE_END
          @viewport.goto_line_end
        end
        @viewport.update(msg)
        nil
      end

      # Switches soft wrapping, keeping the line at the top in view.
      private def toggle_wrap : Nil
        rows = @row_lines.size
        top = @row_lines[@viewport.y_offset]? || 0
        lines = @row_lines.last?.try(&.+(1)) || 1
        @soft_wrap = !@soft_wrap
        document = !@render.nil?
        relayout
        @viewport.x_offset = 0
        if document
          @viewport.y_offset = rows == 0 ? 0 : (@viewport.y_offset.to_f * @row_lines.size / rows).round.to_i
        else
          @viewport.y_offset = @row_lines.index(top) || (top * @row_lines.size // lines)
        end
      end

      private def relayout : Nil
        process_text(@viewport.height + HEIGHT_OFFSET, @viewport.width)
      end

      private def process_text(height : Int32, width : Int32) : Nil
        @viewport.height = height - (help_view.count('\n') + 1)
        @viewport.width = width
        text_style = Style.new.width(width)
        rerender(width)
        @max_width = width
        if @soft_wrap
          @max_width -= @viewport.style.horizontal_border_size + @viewport.style.horizontal_margins + @viewport.style.horizontal_padding
          @max_width -= GUTTER if @show_line_numbers
        end
        @row_lines.clear
        return layout_unwrapped unless @soft_wrap
        @viewport.gutter = nil
        text = String.build do |io|
          @content.split('\n').each_with_index do |line, i|
            line = line.gsub('\t', "    ")
            io << @line_number_style.render("#{(i + 1).to_s.rjust(4)} │ ") if @show_line_numbers
            w = Ansi.width(line)
            if w > @max_width
              idx = 0
              while w > idx
                io << @line_number_style.render("     │ ") if @show_line_numbers && idx != 0
                io << text_style.render(Ansi.cut(line, idx, @max_width + idx)) << '\n'
                @row_lines << i
                idx += @max_width
              end
            else
              io << text_style.render(line) << '\n'
              @row_lines << i
            end
          end
        end
        diff = @viewport.height - (text.count('\n') + 1)
        if diff > 0 && @show_line_numbers
          text += @line_number_style.render("   ~ │ " + "\n   ~ │ " * (diff - 1))
        end
        @viewport.content = text
      end

      # Lays the content out one line per row, for scrolling sideways, with line numbers in the viewport's
      # gutter.
      private def layout_unwrapped : Nil
        lines = @content.split('\n').map(&.gsub('\t', "    "))
        lines.size.times { |i| @row_lines << i }
        count = lines.size
        if @show_line_numbers
          style = @line_number_style
          @viewport.gutter = ->(i : Int32) { style.render(i < count ? "#{(i + 1).to_s.rjust(4)} │ " : "   ~ │ ") }
          @viewport.gutter_width = GUTTER
          (@viewport.max_height - count).times { lines << "" }
        else
          @viewport.gutter = nil
        end
        @viewport.content = lines.join('\n') + "\n"
      end

      # Renders the document again for the text width of a viewport *width* columns wide, dropping the search.
      private def rerender(width : Int32) : Nil
        render = @render || return
        frame = @viewport.style.horizontal_border_size + @viewport.style.horizontal_margins +
                @viewport.style.horizontal_padding + (@show_line_numbers ? GUTTER : 0)
        text_width = @soft_wrap ? Math.max(width - frame, 1) : 0
        return if text_width == @rendered_width
        @rendered_width = text_width
        @original = render.call(text_width)
        @content = @original
        @query = nil
        @match_index = -1
        @match_rendered = ""
        @match_string = ""
      end

      private def begin_search : Nil
        @input = Widgets::TextInput.new
        @input.placeholder = "search"
        @input.prompt = "/"
        @input.prompt_style = Style.new.foreground("240")
        @searching = true
      end

      private def search_done : Nil
        @searching = false
        @match_index = -1
      end

      private def execute_search : Nil
        value = @input.value
        query = Regex.new(value) rescue nil
        @query = nil
        search_done
        return unless query
        template = @match_style.render("$1")
        @content = @content.gsub(Regex.new("(#{query.source})")) { |_, m| template.gsub("$1", m[1]) }
        left, _ = padding_of(@match_style)
        empty = @match_style.render("")
        pattern = Regex.escape(empty[0, left]) + query.source + Regex.escape(empty[left..])
        @query = Regex.new(pattern) rescue nil
      end

      private def next_match : Nil
        step_match { |count| (@match_index + 1) % count }
      end

      private def prev_match : Nil
        step_match do |count|
          i = (@match_index - 1).remainder(count)
          i < 0 ? count - 1 : i
        end
      end

      private def step_match(& : Int32 -> Int32) : Nil
        query = @query || return
        @content = @content.sub(@match_rendered, @match_string) unless @match_rendered.empty?
        all = [] of {Int32, Int32}
        pos = 0
        while (m = query.match_at_byte_index(@content, pos))
          all << {m.byte_begin(0), m.byte_end(0)}
          pos = m.byte_end(0) > m.byte_begin(0) ? m.byte_end(0) : m.byte_end(0) + 1
          break if pos > @content.bytesize
        end
        return if all.empty?
        left, right = padding_of(@match_style)
        @match_index = yield all.size
        start, stop = all[@match_index]
        bytes = @content.to_slice
        lhs = String.new(bytes[0, start])
        rhs = String.new(bytes[start..])
        @match_string = String.new(bytes[start, stop - start])
        inner = String.new(@match_string.to_slice[left, @match_string.bytesize - right - left])
        @match_rendered = @match_highlight_style.render(inner)
        @content = lhs + rhs.sub(@match_string, @match_rendered)

        wrapped = Pager.soft_wrap(@content, @max_width, @soft_wrap)
        if index = wrapped.byte_index(@match_rendered)
          line = String.new(wrapped.to_slice[0, index]).count('\n')
          if line > @viewport.y_offset - 1 + @viewport.visible_lines.size - 1 || line < @viewport.y_offset
            @viewport.y_offset = line
          end
          reveal_column(wrapped, index) unless @soft_wrap
        end
      end

      # Scrolls sideways to show the match starting at byte *index* of *text*.
      private def reveal_column(text : String, index : Int32) : Nil
        before = String.new(text.to_slice[0, index])
        column = Ansi.width(before[((before.rindex('\n') || -1) + 1)..])
        cols = @viewport.max_width - (@viewport.gutter ? @viewport.gutter_width : 0)
        width = Ansi.width(@match_rendered)
        if column < @viewport.x_offset || column + width > @viewport.x_offset + cols
          @viewport.x_offset = column - @viewport.horizontal_step
        end
      end

      # Returns the byte lengths of the style codes *style* puts before and after its text.
      private def padding_of(style : Style) : {Int32, Int32}
        rendered = style.render(" ")
        before = rendered.byte_index(" ") || 0
        {before, rendered.bytesize - 1 - before}
      end
    end

    # Returns *text* with lines wider than *max_width* cut into pieces when *soft_wrap* is on.
    def self.soft_wrap(text : String, max_width : Int32, soft_wrap : Bool) : String
      String.build do |io|
        text.split('\n').each do |line|
          w = Ansi.width(line)
          if soft_wrap && w > max_width
            idx = 0
            while w > idx
              io << Ansi.cut(line, idx, max_width + idx) << '\n'
              idx += max_width
            end
          else
            io << line << '\n'
          end
        end
      end
    end
  end
end
