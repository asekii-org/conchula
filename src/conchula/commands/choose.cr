module Conchula
  CLI.declare Choose, "Choose an option from a list of choices",
    cli_only: %w[limit no-limit input-delimiter output-delimiter strip-ansi quiet-empty] do
    key_map
    arg "options", :strings, "Options to choose from.", optional: true
    flag "limit", :int, "Maximum number of options to pick", default: "1", group: "Selection"
    flag "no-limit", :bool, "Pick unlimited number of options (ignores limit)", group: "Selection"
    flag "ordered", :bool, "Maintain the order of the selected options", env: true
    flag "height", :int, "Height of the list", default: "10", env: true
    flag "cursor", :string, "Prefix to show on item that corresponds to the cursor position", default: "> ", env: true
    flag "show-help", :bool, "Show help keybinds", default: "true", negatable: true, env: true
    flag "timeout", :duration, "Timeout until choose returns selected element", default: "0s", env: true
    flag "mouse", :bool, "Pick options with a click and scroll with the wheel", default: "false", env: true
    flag "header", :string, "Header value", default: "Choose:", env: true
    flag "cursor-prefix", :string, "Prefix to show on the cursor item (hidden if limit is 1)", default: "• ", env: true
    flag "selected-prefix", :string, "Prefix to show on selected items (hidden if limit is 1)", default: "✓ ", env: true
    flag "unselected-prefix", :string, "Prefix to show on unselected items (hidden if limit is 1)", default: "• ", env: true
    flag "selected", :strings, "Options that should start as selected (selects all if given *)", default: "", env: true
    flag "select-if-one", :bool, "Select the given option if there is only one", group: "Selection"
    flag "input-delimiter", :string, "Option delimiter when reading from STDIN", default: "\n", env: true
    flag "output-delimiter", :string, "Option delimiter when writing to STDOUT", default: "\n", env: true
    flag "label-delimiter", :string, "Allows to set a delimiter, so options can be set as label:value", default: "", env: true
    flag "strip-ansi", :bool, "Strip ANSI sequences when reading from STDIN", default: "true", negatable: true, env: true
    padding
    flag "quiet-empty", :bool, "Do not print diagnostics if no options are selected", default: "false", negatable: true, env: true
    styles "cursor.", {"foreground" => "212"}
    styles "header.", {"foreground" => "99"}
    styles "item."
    styles "selected.", {"foreground" => "212"}

    # Returns the option the user picks, or nil when they leave with esc.
    #
    # Raises `Aborted` on ctrl+c, `TimedOut` after *timeout*, and `Error` when *options* is empty or there is no
    # terminal.
    #
    # ```
    # env = Conchula.choose(%w[dev prod], header: "Target?", cursor_style: {foreground: "212"})
    # ```
    def choose(options : Enumerable(String)) : String?
      Commands::Choose.pick(options.to_a, 1, settings).try(&.first?)
    end

    # Returns the options the user picks, at most *limit* of them, or any number when *limit* is nil. Empty when they
    # pick none or leave with esc.
    #
    # Raises `Aborted` on ctrl+c, `TimedOut` after *timeout*, and `Error` when *options* is empty or there is no
    # terminal.
    #
    # ```
    # files = Conchula.choose(Dir.children("."), limit: nil)
    # ```
    def choose(options : Enumerable(String), *, limit : Int32?) : Array(String)
      Commands::Choose.pick(options.to_a, limit, settings) || [] of String
    end
  end
end

module Conchula::Commands
  # `conchula choose`: picks one or more options from a list.
  module Choose
    # An option in the list.
    class Item
      property text : String
      property? selected : Bool
      property order : Int32

      def initialize(@text : String, @selected : Bool = false, @order : Int32 = 0)
      end
    end

    def self.run(v : CLI::Values) : Nil
      input = Stdin.read(strip_ansi: v.bool("strip-ansi")) || ""
      options = v.strings("options")
      settings = Settings.new(v)
      delimiter = v.string("input-delimiter")
      selected = settings.selected
      if options.empty?
        raise Error.new("no options provided, see `conchula choose --help`") if input.empty?
        options = input.split(delimiter)
      elsif selected.empty?
        selected = input.split(delimiter)
      end

      picked = pick(options, v.bool("no-limit") ? nil : v.int("limit"), settings, selected)
      unless picked
        raise Exit.new(1) if v.bool("quiet-empty")
        raise Error.new("nothing selected")
      end
      # An option taken without asking keeps its colors.
      return Conchula.stdout.puts(picked[0]) if settings.select_if_one? && options.size == 1
      Conchula.puts(picked.join(v.string("output-delimiter")))
    end

    # Returns the values of the options the user picks, at most *limit* (nil: any number), or nil when they leave
    # without submitting.
    def self.pick(options : Array(String), limit : Int32?, settings : Settings,
                  selected : Array(String) = settings.selected) : Array(String)?
      raise Error.new("no options to choose from") if options.empty?
      values = {} of String => String
      if settings.label_delimiter.empty?
        options.each { |o| values[o] = o }
      else
        options = options.map do |opt|
          label, sep, value = opt.partition(settings.label_delimiter)
          raise Error.new("invalid option format: #{GoFmt.quote(opt)}") if sep.empty?
          values[label] = value
          label
        end
      end
      return [values[options[0]]] if settings.select_if_one? && options.size == 1

      marks = limit != 1
      max = limit || options.size + 1
      options = options.sort if settings.ordered?

      select_all = selected.size == 1 && selected[0] == "*"
      preselected = selected.to_set
      current_selected = 0
      starting_index = 0
      current_order = 0
      items = options.map_with_index do |option, i|
        order = 0
        is_selected = !selected.empty? && current_selected < max && (select_all || preselected.includes?(option))
        if is_selected
          if max == 1
            starting_index = i
            is_selected = false
          else
            current_selected += 1
            order = current_order
            current_order += 1
          end
        end
        Item.new(option, is_selected, order)
      end

      height = settings.height
      raise Error.new("height must be positive") if height <= 0
      pager = Widgets::Paginator.new
      pager.per_page = height
      pager.total_items = items.size
      pager.kind = Widgets::Paginator::Kind::Dots
      pager.page = starting_index // height

      model = Model.new(items,
        index: starting_index, current_order: current_order, num_selected: current_selected,
        height: height, limit: max, paginator: pager,
        padding: settings.padding, cursor: settings.cursor, header: settings.header,
        selected_prefix: marks ? settings.selected_prefix : "",
        unselected_prefix: marks ? settings.unselected_prefix : "",
        cursor_prefix: marks ? settings.cursor_prefix : "",
        cursor_style: settings.cursor_style, header_style: settings.header_style,
        item_style: settings.item_style, selected_item_style: settings.selected_style,
        show_help: settings.show_help?, toggle: max > 1, toggle_all: limit.nil?)
      TUI::Program.new(model, timeout: settings.timeout, mouse: settings.mouse?, hover: true).run
      return unless model.submitted?

      chosen = model.items
      chosen = chosen.sort_by(&.order) if settings.ordered? && max > 1
      chosen.select(&.selected?).map { |i| values[i.text] }
    end

    # The option list with cursor, selection marks and page dots.
    class Model < TUI::Model
      DOWN     = Widgets::Binding.new(%w(down j ctrl+j ctrl+n))
      UP       = Widgets::Binding.new(%w(up k ctrl+k ctrl+p))
      RIGHT    = Widgets::Binding.new(%w(right l ctrl+f))
      LEFT     = Widgets::Binding.new(%w(left h ctrl+b))
      HOME     = Widgets::Binding.new(%w(g home))
      END_     = Widgets::Binding.new(%w(G end))
      ABORT    = Widgets::Binding.new(%w(ctrl+c), "ctrl+c", "abort")
      QUIT     = Widgets::Binding.new(%w(esc), "esc", "quit")
      SUBMIT   = Widgets::Binding.new(%w(enter shift+enter ctrl+q), "enter", "submit")
      NAVIGATE = Widgets::Binding.new(%w(up down right left), "←↓↑→", "navigate")

      SUBDUED      = Style.new.foreground("#979797")
      VERY_SUBDUED = Style.new.foreground("#3C3C3C")

      getter items : Array(Item)
      getter? submitted = false

      @quitting = false
      @clicks = TUI::ClickTracker.new
      @help = Widgets::Help.new
      @toggle : Widgets::Binding
      @toggle_all : Widgets::Binding

      def initialize(@items : Array(Item), *, @index : Int32, @current_order : Int32, @num_selected : Int32,
                     @height : Int32, @limit : Int32, @paginator : Widgets::Paginator,
                     padding : {Int32, Int32, Int32, Int32}, @cursor : String, header : String,
                     @selected_prefix : String, @unselected_prefix : String, @cursor_prefix : String,
                     @cursor_style : Style, header_style : Style, @item_style : Style, @selected_item_style : Style,
                     @show_help : Bool, toggle : Bool, toggle_all : Bool)
        @frame = Frame.new(padding, header, header_style)
        @toggle = Widgets::Binding.new(%w(space tab x ctrl+space), "x", "toggle", toggle)
        @toggle_all = Widgets::Binding.new(%w(a A ctrl+a), "ctrl+a", "select all", toggle_all)
      end

      def update(msg : TUI::Msg) : TUI::Cmd?
        return mouse(msg) if msg.is_a?(TUI::MouseMsg)
        return nil unless msg.is_a?(TUI::KeyMsg)
        start, stop = @paginator.slice_bounds(@items.size)
        case msg
        when DOWN
          @index += 1
          if @index >= @items.size
            @index = 0
            @paginator.page = 0
          end
          @paginator.next_page if @index >= stop
        when UP
          @index -= 1
          if @index < 0
            @index = @items.size - 1
            @paginator.page = @paginator.total_pages - 1
          end
          @paginator.prev_page if @index < start
        when RIGHT
          @index = (@index + @height).clamp(0, @items.size - 1)
          @paginator.next_page
        when LEFT
          @index = (@index - @height).clamp(0, @items.size - 1)
          @paginator.prev_page
        when END_
          @index = @items.size - 1
          @paginator.page = @paginator.total_pages - 1
        when HOME
          @index = 0
          @paginator.page = 0
        when @toggle_all
          if @limit > 1
            @num_selected < @items.size && @num_selected < @limit ? select_all : deselect_all
          end
        when QUIT
          @quitting = true
          return TUI::QUIT
        when ABORT
          @quitting = true
          return TUI::INTERRUPT
        when @toggle
          toggle unless @limit == 1
        when SUBMIT
          return submit
        end
        nil
      end

      def view : String
        return "" if @quitting
        start, stop = @paginator.slice_bounds(@items.size)
        s = String.build do |io|
          @items[start...stop].each_with_index do |item, i|
            io << row(item, i == @index % @height) << '\n'
          end
          if @paginator.total_pages > 1
            @paginator.active_dot = SUBDUED.render("•")
            @paginator.inactive_dot = VERY_SUBDUED.render("•")
            io << "\n" * (@height - @paginator.items_on_page(@items.size) + 1)
            io << "  " << @paginator.view
          end
        end
        @frame.render([s], (@help.short_view([@toggle, NAVIGATE, SUBMIT, @toggle_all]) if @show_help))
      end

      def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
        !@quitting && index_at(y) ? Tesserula::PointerShape::Pointer : Tesserula::PointerShape::Default
      end

      private def mouse(msg : TUI::MouseMsg) : TUI::Cmd?
        clicked = @clicks.click?(msg)
        case msg.button
        when .wheel_up?   then move_to(@index - 1)
        when .wheel_down? then move_to(@index + 1)
        end
        return nil unless clicked && (index = index_at(msg.y))
        move_to(index)
        return submit if @limit == 1
        toggle
        nil
      end

      private def move_to(index : Int32) : Nil
        return if @items.empty?
        @index = index.clamp(0, @items.size - 1)
        @paginator.page = @index // @height
      end

      # An option takes several rows when its text or style does.
      private def index_at(y : Int32) : Int32?
        top = @frame.top
        return nil if y < top
        start, stop = @paginator.slice_bounds(@items.size)
        (start...stop).find do |i|
          top += Style.lines(row(@items[i], i == @index))[0].size
          y < top
        end
      end

      private def row(item : Item, current : Bool) : String
        lead = current ? @cursor_style.render(@cursor) : " " * UnicodeWidth.of(@cursor)
        if item.selected?
          lead + @selected_item_style.render(@selected_prefix + item.text)
        elsif current
          lead + @cursor_style.render(@cursor_prefix + item.text)
        else
          lead + @item_style.render(@unselected_prefix + item.text)
        end
      end

      private def toggle : Nil
        item = @items[@index]
        if item.selected?
          item.selected = false
          @num_selected -= 1
        elsif @num_selected < @limit
          item.selected = true
          item.order = @current_order
          @num_selected += 1
          @current_order += 1
        end
      end

      private def submit : TUI::Cmd
        @quitting = true
        @items[@index].selected = true if @limit <= 1 && @num_selected < 1
        @submitted = true
        TUI::QUIT
      end

      private def select_all : Nil
        @items.each do |item|
          break if @num_selected >= @limit
          next if item.selected?
          item.selected = true
          item.order = @current_order
          @num_selected += 1
          @current_order += 1
        end
      end

      private def deselect_all : Nil
        @items.each do |item|
          item.selected = false
          item.order = 0
        end
        @num_selected = 0
        @current_order = 0
      end
    end
  end
end
