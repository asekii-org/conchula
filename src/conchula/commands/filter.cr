module Conchula
  CLI.declare Filter, "Filter items from a list",
    cli_only: %w[limit no-limit input-delimiter output-delimiter strip-ansi quiet-empty sort] do
    key_map
    arg "options", :strings, "Options to filter.", optional: true
    flag "indicator", :string, "Character for selection", default: "•", env: true
    styles "indicator.", {"foreground" => "212"}
    flag "limit", :int, "Maximum number of options to pick", default: "1", group: "Selection"
    flag "no-limit", :bool, "Pick unlimited number of options (ignores limit)", group: "Selection"
    flag "select-if-one", :bool, "Select the given option if there is only one", group: "Selection"
    flag "selected", :strings, "Options that should start as selected (selects all if given *)", default: "", env: true
    flag "show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: true
    flag "strict", :bool, "Only returns if anything matched. Otherwise return Filter", default: "true", negatable: true, group: "Selection"
    flag "selected-prefix", :string, "Character to indicate selected items (hidden if limit is 1)", default: " ◉ ", env: true
    styles "selected-indicator.", {"foreground" => "212"}, env: "CONCHULA_FILTER_SELECTED_PREFIX_"
    flag "unselected-prefix", :string, "Character to indicate unselected items (hidden if limit is 1)", default: " ○ ", env: true
    styles "unselected-prefix.", {"foreground" => "240"}
    styles "header.", {"foreground" => "99"}
    flag "header", :string, "Header value", default: "", env: true
    styles "text."
    styles "cursor-text."
    styles "match.", {"foreground" => "212"}
    flag "placeholder", :string, "Placeholder value", default: "Filter...", env: true
    flag "prompt", :string, "Prompt to display", default: "> ", env: true
    styles "prompt.", {"foreground" => "240"}
    styles "placeholder.", {"foreground" => "240"}
    flag "width", :int, "Input width", default: "0", env: true
    flag "height", :int, "Input height", default: "0", env: true
    flag "value", :string, "Initial filter value", default: "", env: true
    flag "reverse", :bool, "Display from the bottom of the screen", env: true
    flag "fuzzy", :bool, "Enable fuzzy matching; otherwise match from start of word", default: "true", negatable: true, env: true
    flag "fuzzy-sort", :bool, "Sort fuzzy results by their scores", default: "true", negatable: true, env: true
    flag "timeout", :duration, "Timeout until filter command aborts", default: "0s", env: true
    flag "mouse", :bool, "Pick options with a click and scroll with the wheel", default: "false", env: true
    flag "input-delimiter", :string, "Option delimiter when reading from STDIN", default: "\n", env: true
    flag "output-delimiter", :string, "Option delimiter when writing to STDOUT", default: "\n", env: true
    flag "strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true
    padding
    flag "quiet-empty", :bool, "Do not print diagnostics if no options are selected", default: "false", negatable: true, env: true
    flag "sort", :bool, "Sort fuzzy results by their scores", default: "true", negatable: true, env: "CONCHULA_FILTER_FUZZY_SORT", hidden: true

    # Returns the option the user picks after narrowing the list by typing, or nil when they leave with esc or nothing
    # matches.
    #
    # Raises `Aborted` on ctrl+c, `TimedOut` after *timeout*, and `Error` when *options* is empty or there is no
    # terminal.
    #
    # ```
    # branch = Conchula.filter(branches, placeholder: "Branch")
    # ```
    def filter(options : Enumerable(String)) : String?
      Commands::Filter.pick(options.to_a, 1, settings).try(&.first?)
    end

    # Returns the options the user marks, at most *limit* of them, or any number when *limit* is nil. Holds the focused
    # option when they mark none, and is empty when nothing matches or they leave with esc.
    #
    # Raises `Aborted` on ctrl+c, `TimedOut` after *timeout*, and `Error` when *options* is empty or there is no
    # terminal.
    #
    # ```
    # files = Conchula.filter(Dir.children("."), limit: nil)
    # ```
    def filter(options : Enumerable(String), *, limit : Int32?) : Array(String)
      Commands::Filter.pick(options.to_a, limit, settings) || [] of String
    end
  end
end

module Conchula::Commands
  # `conchula filter`: narrows a list with a fuzzy search and picks from the matches.
  module Filter
    def self.run(v : CLI::Values) : Nil
      options = v.strings("options")
      if options.empty?
        text = Stdin.read(strip_ansi: v.bool("strip-ansi"))
        options = text && !text.empty? ? text.split(v.string("input-delimiter")) : list_files
      end
      raise Error.new("no options provided, see `conchula filter --help`") if options.empty?

      settings = Settings.new(v)
      limit = v.bool("no-limit") ? nil : v.int("limit")
      picked = pick(options, limit, settings, sort: v.bool("sort") && settings.fuzzy_sort?)
      if picked.nil?
        raise Exit.new(1) if v.bool("quiet-empty")
        raise Error.new("nothing selected")
      end
      Conchula.puts(picked.join(v.string("output-delimiter"))) unless picked.empty?
    end

    # Returns the picked options: nil when the user left with esc, empty when
    # they submitted without a match.
    def self.pick(options : Array(String), limit : Int32?, settings : Settings, *,
                  sort : Bool = settings.fuzzy_sort?) : Array(String)?
      raise Error.new("no options to filter") if options.empty?

      value = settings.value
      input = Widgets::TextInput.new
      input.prompt = settings.prompt
      input.prompt_style = settings.prompt_style
      input.placeholder_style = settings.placeholder_style
      input.placeholder = settings.placeholder
      input.width = settings.width
      input.value = value unless value.empty?

      choices = {} of String => String
      filtering = options.map do |option|
        stripped = Ansi.strip(option)
        choices[stripped] = option
        stripped
      end

      matches = if value.empty?
                  Model.match_all(filtering)
                elsif settings.fuzzy?
                  Fuzzy.find(value, filtering)
                else
                  Model.exact_matches(value, filtering)
                end
      return [matches[0].str] if settings.select_if_one? && matches.size == 1

      model = Model.new(input, Widgets::Viewport.new(settings.height, settings.width),
        choices: choices,
        filtering: filtering,
        matches: matches,
        indicator: settings.indicator,
        header: settings.header,
        styles: Model::Styles.new(
          indicator: settings.indicator_style,
          selected_prefix: settings.selected_indicator_style,
          unselected_prefix: settings.unselected_prefix_style,
          match: settings.match_style,
          header: settings.header_style,
          text: settings.text_style,
          cursor_text: settings.cursor_text_style),
        selected_prefix: settings.selected_prefix,
        unselected_prefix: settings.unselected_prefix,
        height: settings.height,
        padding: settings.padding,
        limit: limit || options.size,
        reverse: settings.reverse?,
        fuzzy: settings.fuzzy?,
        sort: sort,
        strict: settings.strict?,
        show_help: settings.show_help?)
      model.preselect(settings.selected)
      TUI::Program.new(model,
        timeout: settings.timeout,
        alt_screen: settings.height == 0,
        mouse: settings.mouse?,
        hover: true).run

      return unless model.submitted?
      return model.selected.to_a unless model.selected.empty?
      match = model.matches[model.cursor]? if model.cursor >= 0
      match ? [match.str] : [] of String
    end

    # Returns the files below the current directory, skipping `node_modules`, `.git` and dot paths.
    def self.list_files : Array(String)
      files = [] of String
      walk(".", files)
      files
    end

    private def self.walk(dir : String, files : Array(String)) : Nil
      entries = Dir.children(Conchula.context.path(dir)).sort! rescue return
      entries.each do |name|
        path = dir == "." ? name : File.join(dir, name)
        next if path.starts_with?("node_modules") || path.starts_with?(".git") || path.starts_with?('.')
        info = File.info?(Conchula.context.path(path), follow_symlinks: false) || next
        if info.directory?
          walk(path, files)
        else
          files << path
        end
      end
    end

    # The search input over the scrolling list of matches.
    class Model < TUI::Model
      # Styles of the parts of a match line.
      record Styles, indicator : Style, selected_prefix : Style, unselected_prefix : Style,
        match : Style, header : Style, text : Style, cursor_text : Style

      NAVIGATE = Widgets::Binding.new(%w(up down), "↓↑", "navigate")

      # The click target of the input's row; matches are targets by index.
      private INPUT_TARGET = -1

      getter matches : Array(Fuzzy::Match)
      getter selected = Set(String).new
      property cursor = 0
      getter? submitted = false

      # The cursor and height that the viewport's content was built for; nil once the matches or the selection changed.
      @drawn : {Int32, Int32}?
      @quitting = false
      @help = Widgets::Help.new
      @clicks = TUI::ClickTracker.new
      @focus_in = Widgets::Binding.new(%w(/), "/", "search")
      @focus_out = Widgets::Binding.new(%w(esc), "esc", "blur search")
      @down = Widgets::Binding.new(%w(down ctrl+j ctrl+n))
      @up = Widgets::Binding.new(%w(up ctrl+k ctrl+p))
      @n_down = Widgets::Binding.new(%w(j))
      @n_up = Widgets::Binding.new(%w(k))
      @home = Widgets::Binding.new(%w(g home))
      @last = Widgets::Binding.new(%w(G end))
      @toggle_and_next : Widgets::Binding
      @toggle_and_previous : Widgets::Binding
      @toggle : Widgets::Binding
      @toggle_all : Widgets::Binding
      @quit = Widgets::Binding.new(%w(esc), "esc", "quit")
      @abort = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "abort")
      @submit = Widgets::Binding.new(%w(enter shift+enter ctrl+q), "enter", "submit")

      def initialize(@input : Widgets::TextInput, @viewport : Widgets::Viewport, *,
                     @choices : Hash(String, String), @filtering : Array(String), @matches : Array(Fuzzy::Match),
                     @indicator : String, @header : String, @styles : Styles,
                     @selected_prefix : String, @unselected_prefix : String,
                     @height : Int32, @padding : {Int32, Int32, Int32, Int32}, @limit : Int32,
                     @reverse : Bool, @fuzzy : Bool, @sort : Bool, @strict : Bool, @show_help : Bool)
        multi = @limit > 1
        @toggle_and_next = Widgets::Binding.new(%w(tab), "tab", "toggle", enabled: multi)
        @toggle_and_previous = Widgets::Binding.new(%w(shift+tab), "shift+tab", "toggle", enabled: multi)
        @toggle = Widgets::Binding.new(%w(ctrl+space), "ctrl+space", "toggle", enabled: multi)
        @toggle_all = Widgets::Binding.new(%w(ctrl+a), "ctrl+a", "select all", enabled: multi)
      end

      # Selects the options called *names*, or every option for "*", up to the
      # limit. With a limit of one, only moves the cursor there.
      def preselect(names : Array(String)) : Nil
        select_all = names == ["*"]
        wanted = names.to_set
        @matches.each_with_index do |match, i|
          next unless select_all || wanted.includes?(match.str)
          if @limit == 1
            @cursor = i
          elsif @selected.size < @limit
            @selected << match.str
          end
        end
        @drawn = nil
      end

      def init : TUI::Cmd?
        @input.focus
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        query = @input.value
        cmd = @input.update(msg)
        case msg
        when TUI::ResizeMsg
          # Starts from the asked or the window height each time, so repeated resizes don't shrink the list.
          @viewport.height = if @height == 0 || @height > msg.height
                               msg.height - ((@input.view).count('\n') + 1)
                             else
                               @height
                             end
          @viewport.height -= @styles.header.rows(@header)
          @viewport.height -= (help_view).count('\n') + 1 if @show_help
          @viewport.height -= @padding[0] + @padding[2]
          @viewport.width = msg.width - @padding[1] - @padding[3]
          @input.width = @viewport.width
          if @reverse
            @viewport.y_offset = (@matches.size - @viewport.height).clamp(0, @matches.size)
          end
        when TUI::MouseMsg
          target = target_at(msg.y)
          clicked = @clicks.click?(msg, target)
          case msg.button
          when .wheel_up?   then cursor_up if @reverse ? @cursor < @matches.size - 1 : @cursor > 0
          when .wheel_down? then cursor_down if @reverse ? @cursor > 0 : @cursor < @matches.size - 1
          end
          if clicked && target
            if target == INPUT_TARGET
              cmd = @input.move_to(msg.x - @padding[3])
            else
              @cursor = target
              if @limit == 1
                @quitting = true
                @submitted = true
                return TUI::QUIT
              end
              toggle_selection
            end
          end
        when TUI::KeyMsg
          case msg
          when @focus_in
            @input.focus
          when @focus_out
            @input.blur
          when @quit
            @quitting = true
            return TUI::QUIT
          when @abort
            @quitting = true
            return TUI::INTERRUPT
          when @submit
            @quitting = true
            @submitted = true
            return TUI::QUIT
          when @down, @n_down
            cursor_down
          when @up, @n_up
            cursor_up
          when @home
            @cursor = 0
            @reverse ? @viewport.goto_bottom : @viewport.goto_top
          when @last
            @cursor = @choices.size - 1
            @reverse ? @viewport.goto_top : @viewport.goto_bottom
          when @toggle_and_next
            toggle_selection
            cursor_down
          when @toggle_and_previous
            toggle_selection
            cursor_up
          when @toggle
            toggle_selection
          when @toggle_all
            @selected.size < Math.min(@matches.size, @limit) ? select_all : deselect_all
          end
        end
        # Keys, pastes and clipboard text all change the query; filter again whenever it changed.
        refilter if @input.value != query

        focused = @input.focused?
        @focus_in.enabled = !focused
        @focus_out.enabled = focused
        @n_up.enabled = @n_down.enabled = @home.enabled = @last.enabled = !focused
        @cursor = @matches.empty? ? 0 : @cursor.clamp(0, @matches.size - 1)
        cmd
      end

      def view : String
        return "" if @quitting
        draw_matches
        parts = [@input.view]
        parts.unshift(@styles.header.render(@header)) unless @header.empty?
        list = @viewport.render
        # Reversed, the header stays above the input and both go below the list.
        @reverse ? parts.unshift(list) : parts.push(list)
        body = parts.join('\n')
        body += help_view if @show_help
        Style.new.padding(*@padding).render(body)
      end

      def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
        return Tesserula::PointerShape::Default if @quitting
        case target_at(y)
        when nil          then Tesserula::PointerShape::Default
        when INPUT_TARGET then Tesserula::PointerShape::Text
        else                   Tesserula::PointerShape::Pointer
        end
      end

      # Fills the viewport with the matches unless it already shows them as they are.
      private def draw_matches : Nil
        state = {@cursor, @viewport.height}
        return if @drawn == state
        @drawn = state
        @viewport.content = String.build do |io|
          if @reverse && @matches.size < @viewport.height
            io << "\n" * (@viewport.height - @matches.size)
          end
          last = @matches.size - 1
          @matches.size.times do |k|
            io << match_line(@reverse ? last - k : k) << '\n'
          end
        end
      end

      private def match_line(i : Int32) : String
        match = @matches[i]
        String.build do |io|
          if i == @cursor
            io << @styles.indicator.render(@indicator)
            line_style = @styles.cursor_text
          else
            io << " " * Ansi.width(@indicator)
            line_style = @styles.text
          end
          if @selected.includes?(match.str)
            io << @styles.selected_prefix.render(@selected_prefix)
          elsif @limit > 1
            io << @styles.unselected_prefix.render(@unselected_prefix)
          else
            io << ' '
          end
          styled = @choices[match.str]? || match.str
          unless match.matched_indexes.empty?
            ranges = Model.matched_ranges(match.matched_indexes).map do |(start, stop)|
              a, b = Model.visible_range(match.str, start, stop)
              {a, b + 1, @styles.match}
            end
            styled = Conchula.style_ranges(styled, ranges)
          end
          io << line_style.render(styled)
        end
      end

      # The match drawn at row *y*, `INPUT_TARGET` for the input's row, or nil.
      private def target_at(y : Int32) : Int32?
        header = @styles.header.rows(@header)
        input = @padding[0] + header
        top = input + 1
        if @reverse
          top = @padding[0]
          input += Math.max(1, @viewport.height)
        end
        return INPUT_TARGET if y == input
        match_at(y - top)
      end

      private def match_at(row : Int32) : Int32?
        return nil unless 0 <= row < @viewport.height
        line = row + @viewport.y_offset
        line -= Math.max(0, @viewport.height - @matches.size) if @reverse
        return nil if line < 0
        last = @matches.size - 1
        @matches.size.times do |k|
          i = @reverse ? last - k : k
          line -= Style.lines(match_line(i))[0].size
          return i if line < 0
        end
        nil
      end

      private def help_view : String
        bindings = [NAVIGATE, @focus_in, @focus_out, @toggle_and_next, @toggle_all, @submit].select(&.enabled?)
        "\n\n" + @help.short_view(bindings)
      end

      private def refilter : Nil
        offset_from_bottom = @reverse ? Math.max(0, @matches.size - @viewport.y_offset) : 0
        value = @input.value
        candidates = @strict ? @filtering : [value] + @filtering
        @matches = if value.empty?
                     Model.match_all(@filtering)
                   elsif @fuzzy
                     @sort ? Fuzzy.find(value, candidates) : Fuzzy.find_no_sort(value, candidates)
                   else
                     Model.exact_matches(value, candidates)
                   end
        @drawn = nil
        if @reverse
          max_offset = Math.max(0, @matches.size - @viewport.height)
          @viewport.y_offset = (@matches.size - offset_from_bottom).clamp(0, max_offset)
        end
      end

      private def cursor_up : Nil
        n = @matches.size
        return if n == 0
        if @reverse
          @cursor = (@cursor + 1) % n
          @viewport.scroll_up(1) if n - @cursor <= @viewport.y_offset
          @viewport.y_offset = n - @viewport.height if n - @cursor > @viewport.height + @viewport.y_offset
        else
          @cursor = (@cursor - 1 + n) % n
          @viewport.scroll_up(1) if @cursor < @viewport.y_offset
          @viewport.y_offset = n - @viewport.height if @cursor >= @viewport.y_offset + @viewport.height
        end
      end

      private def cursor_down : Nil
        n = @matches.size
        return if n == 0
        if @reverse
          @cursor = (@cursor - 1 + n) % n
          @viewport.scroll_down(1) if n - @cursor > @viewport.height + @viewport.y_offset
          @viewport.goto_top if n - @cursor <= @viewport.y_offset
        else
          @cursor = (@cursor + 1) % n
          @viewport.scroll_down(1) if @cursor >= @viewport.y_offset + @viewport.height
          @viewport.goto_top if @cursor < @viewport.y_offset
        end
      end

      private def toggle_selection : Nil
        match = @matches[@cursor]? || return
        @selected << match.str if !@selected.delete(match.str) && @selected.size < @limit
        @drawn = nil
      end

      private def select_all : Nil
        @matches.each do |match|
          break if @selected.size >= @limit
          @selected << match.str
        end
        @drawn = nil
      end

      private def deselect_all : Nil
        @selected.clear
        @drawn = nil
      end

      # Returns every option as an unscored match.
      def self.match_all(options : Array(String)) : Array(Fuzzy::Match)
        options.map { |o| Fuzzy::Match.new(o) }
      end

      # Returns the options containing *search*, ignoring case.
      def self.exact_matches(search : String, choices : Array(String)) : Array(Fuzzy::Match)
        search = search.downcase
        offsets = [] of Int32
        pos = 0
        search.each_char do |c|
          offsets << pos
          pos += c.bytesize
        end
        matches = [] of Fuzzy::Match
        choices.each_with_index do |choice, i|
          index = choice.downcase.byte_index(search) || next
          matches << Fuzzy::Match.new(choice, i, offsets.map(&.+(index)))
        end
        matches
      end

      # Returns runs of consecutive indexes as `{first, last}` pairs.
      def self.matched_ranges(indexes : Array(Int32)) : Array({Int32, Int32})
        ranges = [] of {Int32, Int32}
        return ranges if indexes.empty?
        first = last = indexes[0]
        indexes.each_with_index do |i, k|
          next if k == 0
          if i == last + 1
            last = i
          else
            ranges << {first, last}
            first = last = i
          end
        end
        ranges << {first, last}
      end

      # Returns the cell columns of the byte offsets *start* and *stop* of *str*.
      def self.visible_range(str : String, start : Int32, stop : Int32) : {Int32, Int32}
        clusters = [] of {Int32, Int32}
        UnicodeWidth.each_cluster(str) { |_, size, width| clusters << {size, Math.max(1, width)} }
        byte_pos = pos = k = 0
        while start > byte_pos && k < clusters.size
          byte_pos += clusters[k][0]
          pos += clusters[k][1]
          k += 1
        end
        first = pos
        while stop > byte_pos && k < clusters.size
          byte_pos += clusters[k][0]
          pos += clusters[k][1]
          k += 1
        end
        {first, pos}
      end
    end
  end
end
