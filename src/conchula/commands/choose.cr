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
      selected = v.strings("selected")
      delimiter = v.string("input-delimiter")
      if !options.empty? && selected.empty?
        selected = input.split(delimiter)
      elsif options.empty?
        raise Error.new("no options provided, see `conchula choose --help`") if input.empty?
        options = input.split(delimiter)
      end

      values = {} of String => String
      label_delimiter = v.string("label-delimiter")
      if label_delimiter.empty?
        options.each { |o| values[o] = o }
      else
        options = options.map do |opt|
          label, sep, value = opt.partition(label_delimiter)
          raise Error.new("invalid option format: #{CLI.go_quote(opt)}") if sep.empty?
          values[label] = value
          label
        end
      end

      if v.bool("select-if-one") && options.size == 1
        Conchula.stdout.puts values[options[0]]
        return
      end

      limit = v.int("limit")
      no_limit = v.bool("no-limit")
      selected_prefix = v.string("selected-prefix")
      unselected_prefix = v.string("unselected-prefix")
      cursor_prefix = v.string("cursor-prefix")
      if limit == 1 && !no_limit
        selected_prefix = unselected_prefix = cursor_prefix = ""
      end
      limit = options.size + 1 if no_limit
      options = options.sort if v.bool("ordered")

      select_all = selected.size == 1 && selected[0] == "*"
      current_selected = 0
      starting_index = 0
      current_order = 0
      items = options.map_with_index do |option, i|
        order = 0
        is_selected = !selected.empty? && current_selected < limit && (select_all || selected.includes?(option))
        if is_selected
          if limit == 1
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

      height = v.int("height")
      raise Error.new("height must be positive") if height <= 0
      pager = Widgets::Paginator.new
      pager.per_page = height
      pager.total_items = items.size
      pager.kind = Widgets::Paginator::Kind::Dots
      pager.page = starting_index // height

      model = Model.new(items,
        index: starting_index, current_order: current_order, num_selected: current_selected,
        height: height, limit: limit, paginator: pager,
        padding: CLI.spacing(v.string("padding")),
        cursor: v.string("cursor"), header: v.string("header"),
        selected_prefix: selected_prefix, unselected_prefix: unselected_prefix, cursor_prefix: cursor_prefix,
        cursor_style: v.style("cursor."), header_style: v.style("header."),
        item_style: v.style("item."), selected_item_style: v.style("selected."),
        show_help: v.bool("show-help"), toggle: no_limit || limit > 1, toggle_all: no_limit)
      TUI::Program.new(model, timeout: v.duration("timeout"), mouse: v.bool("mouse")).run
      unless model.submitted?
        raise Exit.new(1) if v.bool("quiet-empty")
        raise Error.new("nothing selected")
      end

      chosen = model.items
      chosen = chosen.sort_by(&.order) if v.bool("ordered") && limit > 1
      Conchula.puts(chosen.select(&.selected?).map { |i| values[i.text] }.join(v.string("output-delimiter")))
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
      SUBMIT   = Widgets::Binding.new(%w(enter ctrl+q), "enter", "submit")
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
                     @padding : {Int32, Int32, Int32, Int32}, @cursor : String, @header : String,
                     @selected_prefix : String, @unselected_prefix : String, @cursor_prefix : String,
                     @cursor_style : Style, @header_style : Style, @item_style : Style, @selected_item_style : Style,
                     @show_help : Bool, toggle : Bool, toggle_all : Bool)
        @toggle = Widgets::Binding.new(%w(space tab x ctrl+@), "x", "toggle", toggle)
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
        parts = [] of String
        parts << @header_style.render(@header) unless @header.empty?
        parts << s
        if @show_help
          parts << ""
          parts << @help.short_view([@toggle, NAVIGATE, SUBMIT, @toggle_all])
        end
        Style.new.padding(*@padding).render(Conchula.join_vertical(Pos::LEFT, parts))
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
        top = @padding[0]
        top += Style.lines(@header_style.render(@header))[0].size unless @header.empty?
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
