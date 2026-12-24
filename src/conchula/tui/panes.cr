module Conchula::TUI
  # A rectangle of cells counted from the top left corner, which is 0, 0.
  record Rect, x : Int32, y : Int32, width : Int32, height : Int32 do
    def right : Int32
      x + width
    end

    def bottom : Int32
      y + height
    end

    def empty? : Bool
      width <= 0 || height <= 0
    end

    def contains?(px : Int32, py : Int32) : Bool
      px >= x && py >= y && px < right && py < bottom
    end

    # :nodoc:
    def center_x : Int32
      x + width // 2
    end

    # :nodoc:
    def center_y : Int32
      y + height // 2
    end

    # :nodoc:
    def inset(top : Int32, right : Int32, bottom : Int32, left : Int32) : Rect
      Rect.new(x + left, y + top, Math.max(0, width - left - right), Math.max(0, height - top - bottom))
    end
  end

  # The share of a `Split` a node takes: a number of cells, a ratio of the room, or a weighted part of what is left.
  #
  # Each kind takes a *min* and *max* number of cells; the larger *min* wins when they conflict.
  struct Size
    enum Kind
      Cells
      Ratio
      Fill
    end

    getter kind : Kind
    getter value : Float64
    getter min : Int32
    getter max : Int32?

    def initialize(@kind : Kind, @value : Float64, *, @min : Int32 = 0, @max : Int32? = nil)
    end

    # Returns a size of *n* cells.
    def self.cells(n : Int32, *, min : Int32 = 0, max : Int32? = nil) : Size
      new(Kind::Cells, n.to_f, min: min, max: max)
    end

    # Returns a size of *share* (0 to 1) of the room.
    def self.ratio(share : Float64, *, min : Int32 = 0, max : Int32? = nil) : Size
      new(Kind::Ratio, share, min: min, max: max)
    end

    # Returns a size taking *weight* parts of the room the other sizes leave.
    def self.fill(weight : Float64 = 1.0, *, min : Int32 = 0, max : Int32? = nil) : Size
      new(Kind::Fill, weight, min: min, max: max)
    end

    # :nodoc:
    def with(value : Float64) : Size
      Size.new(@kind, value, min: @min, max: @max)
    end

    # :nodoc:
    def limit(length : Int32) : Int32
      if m = @max
        length = Math.min(length, m)
      end
      Math.max(length, @min)
    end
  end

  # The direction a `Split` lays out its children in.
  enum Axis
    # Side by side.
    Row
    # One above the other.
    Column
  end

  # A node of a `Panes` layout.
  abstract class Node
    property size : Size
    getter parent : Branch?
    # :nodoc:
    property rect = Rect.new(0, 0, 0, 0)

    def initialize(@size : Size)
    end

    # Whether the node is folded to its title row; only children of a column fold.
    getter? folded = false

    # Returns the name shown in a `Stack`'s tab bar and on the title row of a folded node.
    abstract def title : String

    # Yields each `Leaf` below the node, in order.
    def each_leaf(& : Leaf ->) : Nil
      list = [] of Leaf
      collect(list)
      list.each { |l| yield l }
    end

    # :nodoc:
    abstract def collect(into : Array(Leaf)) : Nil

    # :nodoc:
    def parent=(@parent : Branch?) : Nil
    end

    # :nodoc:
    def folded=(@folded : Bool) : Nil
    end
  end

  # A pane: a named `Model` drawn in its own rectangle.
  class Leaf < Node
    getter name : String
    getter model : Model
    # Whether `ctrl+space x` may close the pane.
    property? closable : Bool
    # Whether the pane may be folded, alone or with the panes around it.
    property? foldable : Bool
    getter? focused = false
    # :nodoc:
    property id = -1

    def initialize(@name : String, @model : Model, size : Size = Size.fill, *, @closable : Bool = true,
                   @foldable : Bool = true)
      super(size)
    end

    def title : String
      @name
    end

    def collect(into : Array(Leaf)) : Nil
      into << self
    end

    # :nodoc:
    def focused=(value : Bool) : Nil
      @focused = value
      @model.focused = value
    end
  end

  # A node holding other nodes.
  abstract class Branch < Node
    getter children : Array(Node)

    def initialize(@children : Array(Node), size : Size)
      super(size)
      @children.each(&.parent = self)
    end

    def collect(into : Array(Leaf)) : Nil
      @children.each(&.collect(into))
    end

    # :nodoc:
    #
    # Adds *node* as the child at *index*, by default the last one.
    def adopt(node : Node, index : Int32 = @children.size) : Nil
      @children.insert(index, node)
      node.parent = self
    end
  end

  # Children laid out along an `Axis`, with a divider line or a `#gap` between each two, optionally inside a box.
  class Split < Branch
    getter axis : Axis
    # The box drawn around the children; with one, the dividers join its edges.
    property frame : Border
    # The text set into the top edge of the `#frame`: a title in the `Panes#tab_style`, or as it is if it carries
    # styles.
    property heading : String = ""
    # The text set into the bottom edge of the `#frame`; it may carry styles.
    property caption : String = ""
    # The style of the `#frame` and dividers, or nil for the `Panes#divider_style`.
    property frame_style : Style? = nil
    # The blank cells between each two children, or nil for a divider line.
    property gap : Int32?
    # The blank cells around the children, inside the `#frame`: top, right, bottom, left.
    property padding : {Int32, Int32, Int32, Int32}
    # Whether the user may move the dividers between the children.
    property? resizable = true
    # Whether the facing edges of the children take the place of a divider line, for children that draw frames
    # of their own. Dragging either edge moves both.
    property? touching = false

    def initialize(@axis : Axis, children : Array(Node), size : Size = Size.fill, *, @frame : Border = Border::NONE,
                   @gap : Int32? = nil, @padding : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0})
      super(children, size)
    end

    def framed? : Bool
      !@frame.none?
    end

    # :nodoc:
    def separator : Int32
      @gap || (@touching ? 0 : 1)
    end

    # :nodoc:
    # Whether a line is drawn between each two children.
    def ruled? : Bool
      @gap.nil? && !@touching
    end

    # :nodoc:
    # The cells that hold the divider at *start*, where the child before it ends.
    def grip(start : Int32) : Range(Int32, Int32)
      @touching && separator == 0 ? (start - 1...start + 1) : (start...start + separator)
    end

    # :nodoc:
    # The room inside the frame.
    def inside : Rect
      framed? ? rect.inset(1, 1, 1, 1) : rect
    end

    # :nodoc:
    # The room the children share, inside the frame and padding.
    def content : Rect
      inside.inset(*@padding)
    end

    # Returns the `#heading`, or the title of the first child when it is empty.
    def title : String
      return @heading unless @heading.empty?
      @children.first?.try(&.title) || ""
    end
  end

  # Children sharing one rectangle, the `#active` one shown, with the `#titles` of all when there are several.
  class Stack < Branch
    property active = 0
    # Where a stack shows the titles of its children.
    enum Titles
      # Side by side in one tab bar.
      Tabs

      # Each on its own row, the active child open below its title. A stack too low for that shows tabs.
      Rows

      # Nowhere.
      None
    end

    property titles : Titles

    def initialize(children : Array(Node), size : Size = Size.fill, *, @titles : Titles = Titles::Tabs)
      super(children, size)
    end

    def title : String
      @children[@active]?.try(&.title) || ""
    end

    # :nodoc:
    #
    # The titles its rectangle has room for.
    def shown_titles : Titles
      return Titles::None if @children.size < 2
      @titles.rows? && @rect.height <= @children.size ? Titles::Tabs : @titles
    end

    # :nodoc:
    #
    # The rectangle its children share, inside the titles.
    def body : Rect
      case shown_titles
      in .tabs? then @rect.inset(1, 0, 0, 0)
      in .rows? then @rect.inset(@active + 1, 0, @children.size - @active - 1, 0)
      in .none? then @rect
      end
    end

    # :nodoc:
    #
    # The child whose title row is at *y*.
    def row_at(y : Int32) : Node?
      inner = body
      return if y >= inner.y && y < inner.bottom
      @children[y < inner.y ? y - @rect.y : y - @rect.y - inner.height]?
    end
  end

  # Returns a `Leaf` showing *model* under *name*.
  def self.pane(name : String, model : Model, size : Size = Size.fill, *, closable : Bool = true,
                foldable : Bool = true) : Leaf
    Leaf.new(name, model, size, closable: closable, foldable: foldable)
  end

  # Returns a `Split` laying *nodes* out side by side, inside *frame* titled *heading*.
  #
  # *gap* blank cells replace the divider line between each two; *padding* is top, right, bottom, left.
  def self.row(*nodes : Node, size : Size = Size.fill, frame : Border = Border::NONE, heading : String = "",
               gap : Int32? = nil, padding : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0}) : Split
    Split.new(Axis::Row, nodes.to_a.map(&.as(Node)), size, frame: frame, gap: gap, padding: padding).tap(&.heading = heading)
  end

  # Returns a `Split` laying *nodes* out one above the other, inside *frame* titled *heading*.
  #
  # *gap* blank lines replace the divider line between each two; *padding* is top, right, bottom, left.
  def self.column(*nodes : Node, size : Size = Size.fill, frame : Border = Border::NONE, heading : String = "",
                  gap : Int32? = nil, padding : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0}) : Split
    Split.new(Axis::Column, nodes.to_a.map(&.as(Node)), size, frame: frame, gap: gap, padding: padding).tap(&.heading = heading)
  end

  # Returns a `Split` holding only *node*, inside *frame* titled *heading*; *padding* is top, right, bottom, left.
  def self.box(node : Node, size : Size = Size.fill, frame : Border = Border::ROUNDED, heading : String = "",
               padding : {Int32, Int32, Int32, Int32} = {0, 0, 0, 0}) : Split
    row(node, size: size, frame: frame, heading: heading, padding: padding)
  end

  # Returns a `Stack` of *nodes*.
  def self.stack(*nodes : Node, size : Size = Size.fill, titles : Stack::Titles = Stack::Titles::Tabs) : Stack
    Stack.new(nodes.to_a.map(&.as(Node)), size, titles: titles)
  end

  # A message for, or from a command of, one pane of a `Panes`.
  class PaneMsg < Msg
    getter pane : Int32
    getter msg : Msg

    def initialize(@pane : Int32, @msg : Msg)
    end
  end

  # A `Model` showing several models in panes laid out by a tree of `Leaf`, `Split` and `Stack` nodes.
  #
  # Keys and pastes go to the focused pane, mouse events to the pane under the pointer in its own coordinates, and
  # each pane's commands report back to it alone. A pane whose model quits is closed, unless `#on_quit` says
  # otherwise; the `Panes` quits when no pane is left. `ctrl+space` starts a pane command:
  #
  # ```text
  # h j k l, arrows   focus the pane in that direction
  # o tab / O         focus the next / previous pane
  # n p               show the next / previous tab of a stack
  # f / F             fold the focused pane to its title row / unfold every pane
  # H J K L           move the divider beside the focused pane in that direction
  # z                 zoom the focused pane to the whole screen and back
  # x                 close the focused pane
  # ctrl+space        send ctrl+space to the focused pane
  # ```
  class Panes < Model
    PREFIX = "ctrl+space"

    # The room a folded node takes in its column.
    private TITLE_ROW = Size.cells(1, min: 1, max: 1)

    # How far one key press moves a divider.
    private COLUMN_STEP = 4
    private ROW_STEP    = 2

    # A divider held by the pointer, *offset* cells past the length of *before*.
    private record Drag, split : Split, before : Node, after : Node, offset : Int32

    enum Command
      Left
      Down
      Up
      Right
      Next
      Previous
      NextTab
      PreviousTab
      Fold
      UnfoldAll
      MoveLeft
      MoveDown
      MoveUp
      MoveRight
      Zoom
      Close
      SendPrefix
    end

    COMMANDS = {
      "h" => Command::Left, "left" => Command::Left, "j" => Command::Down, "down" => Command::Down,
      "k" => Command::Up, "up" => Command::Up, "l" => Command::Right, "right" => Command::Right,
      "o" => Command::Next, "tab" => Command::Next, "O" => Command::Previous, "shift+tab" => Command::Previous,
      "n" => Command::NextTab, "p" => Command::PreviousTab, "f" => Command::Fold, "F" => Command::UnfoldAll,
      "H" => Command::MoveLeft, "J" => Command::MoveDown, "K" => Command::MoveUp, "L" => Command::MoveRight,
      "z" => Command::Zoom, "x" => Command::Close,
      PREFIX => Command::SendPrefix,
    }

    getter root : Node?
    getter focused : Leaf?
    # Whether `ctrl+space` was pressed and the next key is a pane command.
    getter? pending = false
    # Keys and what they do, shown on the last line in place of the view.
    # Without them that line lists the pane keys while `#pending?`.
    property hint : Array({String, String})? = nil
    getter? zoomed = false
    getter width = 0
    getter height = 0
    property divider_style : Style = Style.new.foreground("240")
    # Whether the splits `#add` makes are `Split#touching?`.
    property? touching = false
    property tab_style : Style = Style.new.foreground("245")
    property active_tab_style : Style = Style.new.foreground("212").bold

    @leaves = {} of Int32 => Leaf
    @visible = [] of Leaf
    @sizes = {} of Int32 => {Int32, Int32}
    @capture : Leaf? = nil
    @drag : Drag? = nil
    @on_quit : Proc(Leaf, Bool, Cmd?)? = nil
    @next_id = 0

    def initialize(root : Node)
      @root = root
      root.each_leaf { |l| register(l) }
      leaf = first_shown(root)
      @focused = leaf
      leaf.try(&.focused = true)
    end

    # Calls the block instead of closing a pane whose model quits; it receives the pane and whether the model was
    # interrupted, and returns a command.
    def on_quit(&@on_quit : Leaf, Bool -> Cmd?) : Nil
    end

    # Returns every pane, in layout order.
    def leaves : Array(Leaf)
      list = [] of Leaf
      @root.try &.each_leaf { |l| list << l }
      list
    end

    # Returns the panes on screen.
    def visible : Array(Leaf)
      @visible.dup
    end

    # Returns the pane named *name*, or nil.
    def []?(name : String) : Leaf?
      @leaves.each_value.find { |l| l.name == name }
    end

    # Returns the pane named *name*; raises `KeyError` when there is none.
    def [](name : String) : Leaf
      self[name]? || raise KeyError.new("no pane #{name.inspect}")
    end

    # Gives *leaf* the keys, showing the tab it is in and unfolding it, and returns the commands its resize needs.
    def focus(leaf : Leaf) : Cmd?
      old = @focused
      return nil if old == leaf
      old.try(&.focused = false)
      @focused = leaf
      leaf.focused = true
      revealed = false
      child = leaf.as(Node)
      while parent = child.parent
        if parent.is_a?(Stack) && (i = parent.children.index(child)) && parent.active != i
          parent.active = i
          revealed = true
        end
        if child.folded?
          child.folded = false
          revealed = true
        end
        child = parent
      end
      revealed || @zoomed ? relayout : nil
    end

    # Adds *node* next to *beside* along *axis*, or at the end of the root when *beside* is nil, and returns the
    # commands its models start with.
    def add(node : Node, beside : Leaf? = nil, axis : Axis = Axis::Row) : Cmd?
      cmds = [] of Cmd?
      node.each_leaf do |l|
        register(l)
        cmds << wrap(l, l.model.init)
      end
      if (target = beside || @root).nil?
        @root = node
        node.parent = nil
      elsif (parent = target.parent).is_a?(Split) && parent.axis == axis
        parent.adopt(node, parent.children.index!(target) + 1)
      elsif target.is_a?(Split) && target.axis == axis && beside.nil?
        target.adopt(node)
      else
        split = Split.new(axis, [] of Node, target.size)
        split.touching = @touching
        replace(target, split)
        target.size = Size.fill
        split.adopt(target)
        split.adopt(node)
      end
      if @focused.nil?
        leaf = first_shown(node)
        @focused = leaf
        leaf.try(&.focused = true)
      end
      cmds << relayout
      TUI.batch(cmds)
    end

    # Shows *node* in place of *over*, which comes back when *node*'s panes close, focuses it and returns the
    # commands its models start with.
    def cover(node : Node, over : Leaf) : Cmd?
      cmds = [] of Cmd?
      node.each_leaf do |l|
        register(l)
        cmds << wrap(l, l.model.init)
      end
      stack = over.parent.as?(Stack)
      unless stack
        stack = Stack.new([] of Node, over.size, titles: Stack::Titles::None)
        replace(over, stack)
        over.size = Size.fill
        stack.adopt(over)
      end
      stack.adopt(node)
      stack.active = stack.children.size - 1
      cmds << relayout
      first_shown(node).try { |l| cmds << focus(l) }
      TUI.batch(cmds)
    end

    # Removes *leaf* and returns the commands the new layout needs, or `QUIT` when no pane is left.
    def close(leaf : Leaf) : Cmd?
      return nil unless @leaves.delete(leaf.id)
      @sizes.delete(leaf.id)
      @capture = nil if @capture == leaf
      stack = leaf.parent.as?(Stack)
      detach(leaf)
      if @focused == leaf
        @focused = nil
        @zoomed = false
        if root = @root
          # The pane a closed one covered takes its place.
          under = stack.try { |s| s.children.empty? ? nil : first_shown(s) }
          neighbour = under || @visible.reject(leaf).first? || first_shown(root)
          @focused = neighbour
          neighbour.try(&.focused = true)
        end
      end
      return QUIT if @root.nil?
      relayout
    end

    # Zooms the focused pane to the whole screen, or back, and returns the commands its resize needs.
    def zoomed=(value : Bool) : Cmd?
      return nil if value == @zoomed || (value && @focused.nil?)
      @zoomed = value
      relayout
    end

    # Folds *leaf* to its title row and returns the commands the new layout needs.
    #
    # Panes fold in columns: a pane in a row, box or stack folds together with it. Nothing happens while zoomed, when
    # a pane that would fold is not `Leaf#foldable?`, or when nothing else in the column is open. The focus moves
    # out of the folded panes.
    def fold(leaf : Leaf) : Cmd?
      node, column, inside, open = folding(leaf) || return nil
      at = column.children.index!(node)
      node.folded = true
      cmd = nil
      if (focused = @focused) && inside.includes?(focused)
        nearest = column.children[open.min_by { |i| (i - at).abs }]
        cmd = first_shown(nearest).try { |l| focus(l) }
      end
      TUI.batch(cmd, relayout)
    end

    # Unfolds every pane and returns the commands the new layout needs.
    def unfold_all : Cmd?
      changed = false
      @leaves.each_value do |l|
        node = l.as(Node?)
        while node
          changed ||= node.folded?
          node.folded = false
          node = node.parent
        end
      end
      changed ? relayout : nil
    end

    def init : Cmd?
      TUI.batch(leaves.map { |l| wrap(l, l.model.init) })
    end

    def update(msg : Msg) : Cmd?
      case msg
      when PaneMsg   then routed(msg)
      when ResizeMsg then resize(msg.width, msg.height)
      when KeyMsg    then key(msg)
      when MouseMsg  then mouse(msg)
      else
        @pending = false if msg.is_a?(PasteMsg)
        @focused.try { |l| deliver(l, msg) }
      end
    end

    # Sends *msg* to *leaf*'s model and returns the commands that answer it.
    def deliver(leaf : Leaf, msg : Msg) : Cmd?
      wrap(leaf, leaf.model.update(msg))
    end

    def view : String
      root = @root || return ""
      lines = if @zoomed && (f = @focused)
                draw(f)
              else
                draw(root)
              end
      if hint = @hint || (Panes.hints(prefix_keys) if @pending)
        lines[-1] = hint_line(hint) unless lines.empty?
      end
      lines.join('\n')
    end

    # Returns the keys that do something now when pressed after `PREFIX`.
    def prefix_keys : Array(String)
      keys = [] of String
      return keys unless leaf = @focused
      several = @visible.size > 1
      {"h" => Command::Left, "j" => Command::Down, "k" => Command::Up, "l" => Command::Right}.each do |key, command|
        keys << key if neighbour(leaf, command)
      end
      keys << "o" if several
      keys << "n" << "p" if tabbed?(leaf)
      keys << "f" if folding(leaf)
      keys << "F" if @leaves.each_value.any? { |other| folded?(other) }
      keys << "H" << "L" if divider(leaf, Axis::Row)
      keys << "J" << "K" if divider(leaf, Axis::Column)
      keys << "z" if @zoomed || several
      keys << "x" if leaf.closable?
      keys
    end

    # Most useful first, since a narrow line drops from the end.
    HINTS = [
      { {"h", "j", "k", "l"}, "go" },
      { {"x"}, "close" },
      { {"z"}, "zoom" },
      { {"o"}, "next" },
      { {"n", "p"}, "tabs" },
      { {"f"}, "fold" },
      { {"F"}, "unfold all" },
      { {"H", "J", "K", "L"}, "resize" },
    ]
    private HINT_KEY   = Style.new.foreground("212").bold
    private HINT_LABEL = Style.new.foreground("245")

    # Returns *keys*, as `#prefix_keys` gives them, grouped with what they do, for `#hint=`.
    def self.hints(keys : Array(String)) : Array({String, String})
      HINTS.compact_map do |names, label|
        held = names.to_a.select { |name| keys.includes?(name) }
        {held.join('/'), label} unless held.empty?
      end
    end

    # Drops hints from the end until the line fits, but never the way out.
    private def hint_line(hint : Array({String, String})) : String
      items = hint.map { |key, label| "#{HINT_KEY.render(key)} #{HINT_LABEL.render(label)}" }
      cancel = "#{HINT_KEY.render("esc")} #{HINT_LABEL.render("cancel")}"
      lead = "#{HINT_LABEL.render("#{PREFIX} …")}  "
      gap = HINT_LABEL.render(" • ")
      loop do
        line = lead + (items + [cancel]).join(gap)
        return Panes.fit(line, @width, 1).first if items.empty? || Ansi.width(line) <= @width
        items.pop
      end
    end

    private def tabbed?(leaf : Leaf) : Bool
      node = leaf.parent
      while node
        return true if node.is_a?(Stack) && node.children.size > 1
        node = node.parent
      end
      false
    end

    private def folded?(node : Node) : Bool
      current : Node? = node
      while current
        return true if current.folded?
        current = current.parent
      end
      false
    end

    def pointer_shape(x : Int32, y : Int32) : Tesserula::PointerShape
      if drag = @drag
        return resize_shape(drag.split)
      end
      root = @root
      if root && !@zoomed && !@capture && (divider = divider_at(root, x, y))
        return resize_shape(divider[0])
      end
      if leaf = @capture || @visible.find(&.rect.contains?(x, y))
        return leaf.model.pointer_shape(x - leaf.rect.x, y - leaf.rect.y)
      end
      return Tesserula::PointerShape::Default if root.nil? || @zoomed
      titled(root, x, y) ? Tesserula::PointerShape::Pointer : Tesserula::PointerShape::Default
    end

    private def resize_shape(split : Split) : Tesserula::PointerShape
      split.axis.row? ? Tesserula::PointerShape::EwResize : Tesserula::PointerShape::NsResize
    end

    # Gives *leaf* the size *size* and lays the panes out again.
    def resize_pane(leaf : Leaf, size : Size) : Cmd?
      return nil if leaf.size == size
      leaf.size = size
      relayout
    end

    private def resize(width : Int32, height : Int32) : Cmd?
      @width = width
      @height = height
      relayout
    end

    private def key(msg : KeyMsg) : Cmd?
      name = msg.key.to_s
      if @pending
        @pending = false
        command = COMMANDS[name]? || return nil
        return run(command, msg)
      end
      if name == PREFIX
        @pending = true
        return nil
      end
      @focused.try { |l| deliver(l, msg) }
    end

    private def run(command : Command, msg : KeyMsg) : Cmd?
      focused = @focused || return nil
      case command
      in .left?, .down?, .up?, .right?
        (leaf = neighbour(focused, command)) ? focus(leaf) : nil
      in .next?, .previous?
        list = @visible
        return nil if list.size < 2
        i = list.index(focused) || 0
        focus(list[(i + (command.next? ? 1 : -1)) % list.size])
      in .next_tab?, .previous_tab?
        flip(focused, command.next_tab? ? 1 : -1)
      in .fold?
        fold(focused)
      in .unfold_all?
        unfold_all
      in .move_left?
        push(focused, Axis::Row, -COLUMN_STEP)
      in .move_down?
        push(focused, Axis::Column, ROW_STEP)
      in .move_up?
        push(focused, Axis::Column, -ROW_STEP)
      in .move_right?
        push(focused, Axis::Row, COLUMN_STEP)
      in .zoom?
        self.zoomed = !@zoomed
      in .close?
        focused.closable? ? close(focused) : nil
      in .send_prefix?
        deliver(focused, msg)
      end
    end

    # Returns the pane on screen nearest *from* in the direction of *command*.
    private def neighbour(from : Leaf, command : Command) : Leaf?
      f = from.rect
      best = nil
      best_score = {Int32::MAX, Int32::MAX}
      @visible.each do |l|
        next if l == from
        r = l.rect
        score = case command
                when .left?  then r.right <= f.x ? {f.x - r.right, (r.center_y - f.center_y).abs} : nil
                when .right? then r.x >= f.right ? {r.x - f.right, (r.center_y - f.center_y).abs} : nil
                when .up?    then r.bottom <= f.y ? {f.y - r.bottom, (r.center_x - f.center_x).abs} : nil
                else              r.y >= f.bottom ? {r.y - f.bottom, (r.center_x - f.center_x).abs} : nil
                end
        next unless score
        if (score <=> best_score) < 0
          best = l
          best_score = score
        end
      end
      best
    end

    # Shows the tab *step* away in the nearest stack around *leaf* and focuses its first pane.
    private def flip(leaf : Leaf, step : Int32) : Cmd?
      node = leaf.as(Node)
      while parent = node.parent
        if parent.is_a?(Stack) && parent.children.size > 1
          parent.active = (parent.active + step) % parent.children.size
          shown = first_shown(parent.children[parent.active]) || return relayout
          return TUI.batch(relayout, focus(shown))
        end
        node = parent
      end
      nil
    end

    # Returns the nearest node around *leaf* with siblings in a column, and that column.
    private def fold_target(leaf : Leaf) : {Node, Split}?
      node = leaf.as(Node)
      while parent = node.parent
        return {node, parent} if parent.is_a?(Split) && parent.axis.column? && parent.children.size > 1
        node = parent
      end
      nil
    end

    # Returns what folding *leaf* folds, its column, the panes inside and the indices of the siblings left open, or
    # nil when it can't fold now.
    private def folding(leaf : Leaf) : {Node, Split, Array(Leaf), Array(Int32)}?
      return nil if @zoomed
      node, column = fold_target(leaf) || return nil
      return nil if node.folded?
      inside = [] of Leaf
      node.collect(inside)
      return nil unless inside.all?(&.foldable?)
      open = (0...column.children.size).reject { |i| column.children[i].same?(node) || column.children[i].folded? }
      {node, column, inside, open} unless open.empty?
    end

    private def mouse(msg : MouseMsg) : Cmd?
      @pending = false if msg.press?
      if leaf = @capture
        @capture = nil if msg.release?
        return deliver(leaf, local(msg, leaf))
      end
      if drag = @drag
        return drag(drag, msg)
      end
      return nil if msg.press? && msg.button.left? && grab(msg)
      leaf = @visible.find(&.rect.contains?(msg.x, msg.y))
      unless leaf
        return nil if msg.release? || msg.motion? || msg.wheel?
        return title_click(msg)
      end
      if msg.motion?
        return msg.button.none? ? deliver(leaf, local(msg, leaf)) : nil
      end
      cmds = [] of Cmd?
      if !msg.wheel? && !msg.release?
        cmds << focus(leaf)
        @capture = leaf
      end
      cmds << deliver(leaf, local(msg, leaf))
      TUI.batch(cmds)
    end

    # Moves the divider next to *leaf* along *axis*.
    private def push(leaf : Leaf, axis : Axis, step : Int32) : Cmd?
      return nil unless found = divider(leaf, axis)
      split, node, moved = found
      slide(split, node, moved, span(split, node) + step)
    end

    # Returns the nodes around the divider after *leaf*, or the one before it when
    # it is last, in the nearest split along *axis* that has one.
    private def divider(leaf : Leaf, axis : Axis) : {Split, Node, Node}?
      return nil if @zoomed
      node : Node = leaf
      while parent = node.parent
        if parent.is_a?(Split) && parent.axis == axis && parent.resizable?
          index = parent.children.index!(node)
          if after = open_after(parent, index)
            return {parent, node, after}
          elsif before = open_before(parent, index)
            return {parent, before, node}
          end
        end
        node = parent
      end
      nil
    end

    private def open_after(split : Split, index : Int32) : Node?
      split.children.each_with_index { |child, i| return child if i > index && !child.folded? }
      nil
    end

    private def open_before(split : Split, index : Int32) : Node?
      split.children[0, index].reverse_each { |child| return child unless child.folded? }
      nil
    end

    private def span(split : Split, node : Node) : Int32
      split.axis.row? ? node.rect.width : node.rect.height
    end

    # Gives *before* the length *length* and its neighbour *after* the rest of
    # what the two have, within their limits. Every size keeps its kind.
    private def slide(split : Split, before : Node, after : Node, length : Int32) : Cmd?
      both = span(split, before) + span(split, after)
      low = Math.max(Math.max(before.size.min, 1), both - (after.size.max || both))
      high = Math.min(both - Math.max(after.size.min, 1), before.size.max || both)
      return nil if low > high
      length = length.clamp(low, high)
      return nil if length == span(split, before)

      weigh(split, before, after) if before.size.kind.fill? || after.size.kind.fill?
      resize_child(split, before, length)
      resize_child(split, after, both - length)
      relayout
    end

    # Makes the lengths of the open fills of *split* their weights, and scales
    # the folded ones along, so that they unfold to their share.
    private def weigh(split : Split, before : Node, after : Node) : Nil
      fills = split.children.select(&.size.kind.fill?)
      open = fills.reject(&.folded?)
      weights = open.sum(&.size.value)
      return unless weights > 0
      scale = open.sum { |node| span(split, node) } / weights
      fills.each do |node|
        node.size = node.size.with(node.folded? ? node.size.value * scale : span(split, node).to_f)
      end
    end

    private def resize_child(split : Split, node : Node, length : Int32) : Nil
      if node.size.kind.ratio?
        content = split.content
        room = (split.axis.row? ? content.width : content.height) - split.separator * (split.children.size - 1)
        share = length / room
        # The layout rounds down.
        while (room * share).floor < length
          share = share.next_float
        end
        node.size = node.size.with(share)
      else
        node.size = node.size.with(length.to_f)
      end
    end

    # Holds the divider under the pointer. Returns whether there is one.
    private def grab(msg : MouseMsg) : Bool
      return false if @zoomed
      return false unless (root = @root) && (found = divider_at(root, msg.x, msg.y))
      split, before, after = found
      @drag = Drag.new(split, before, after, along(split, msg) - span(split, before))
      true
    end

    private def drag(drag : Drag, msg : MouseMsg) : Cmd?
      split = drag.split
      held = !@zoomed && {drag.before, drag.after}.all? { |node| !node.folded? && split.children.includes?(node) }
      @drag = nil if msg.release? || !held
      return nil if !held || msg.wheel?
      slide(split, drag.before, drag.after, along(split, msg) - drag.offset)
    end

    private def along(split : Split, msg : MouseMsg) : Int32
      split.axis.row? ? msg.x : msg.y
    end

    # Returns the split whose divider is at *x*, *y*, and the open children on
    # both sides of it.
    private def divider_at(node : Node, x : Int32, y : Int32) : {Split, Node, Node}?
      case node
      when Stack
        node.children[node.active]?.try { |child| divider_at(child, x, y) }
      when Split
        row = node.axis.row?
        at = row ? x : y
        node.children.each_with_index do |child, i|
          start = row ? child.rect.right : child.rect.bottom
          if i < node.children.size - 1 && node.grip(start).includes?(at) && node.inside.contains?(x, y)
            return nil unless node.resizable?
            before = child.folded? ? open_before(node, i) : child
            after = open_after(node, i)
            return before && after ? {node, before, after} : nil
          end
          if child.rect.contains?(x, y)
            return child.folded? ? nil : divider_at(child, x, y)
          end
        end
        nil
      end
    end

    private def local(msg : MouseMsg, leaf : Leaf) : MouseMsg
      msg.at(msg.x - leaf.rect.x, msg.y - leaf.rect.y)
    end

    # Shows the pane whose tab or title row was clicked.
    private def title_click(msg : MouseMsg) : Cmd?
      return nil if @zoomed
      titled(@root, msg.x, msg.y).try { |n| first_shown(n) }.try { |l| focus(l) }
    end

    # Returns the node whose title is on screen at *x*, *y*.
    private def titled(node : Node?, x : Int32, y : Int32) : Node?
      return nil unless node && node.rect.contains?(x, y)
      return node if node.folded?
      case node
      when Stack
        unless node.body.contains?(x, y)
          return node.shown_titles.rows? ? node.row_at(y) : tab_at(node, x)
        end
        titled(node.children[node.active]?, x, y)
      when Split
        node.children.each { |c| (n = titled(c, x, y)) && return n }
        nil
      end
    end

    private def tab_at(stack : Stack, x : Int32) : Node?
      right = stack.rect.x
      stack.children.find do |child|
        right += Ansi.width(@tab_style.pill(child.title))
        x < right
      end
    end

    private def routed(msg : PaneMsg) : Cmd?
      leaf = @leaves[msg.pane]? || return nil
      case inner = msg.msg
      when QuitMsg      then quit(leaf, false)
      when InterruptMsg then quit(leaf, true)
      when BatchMsg     then TUI.batch(inner.cmds.map { |c| wrap(leaf, c) })
      else                   deliver(leaf, inner)
      end
    end

    private def quit(leaf : Leaf, interrupted : Bool) : Cmd?
      if handler = @on_quit
        handler.call(leaf, interrupted)
      else
        close(leaf)
      end
    end

    # Returns *cmd* with its message addressed to *leaf*; quitting and interrupting close the pane, not the program.
    private def wrap(leaf : Leaf, cmd : Cmd?) : Cmd?
      return nil unless cmd
      id = leaf.id
      -> { address(id, cmd.call) }
    end

    private def address(id : Int32, msg : Msg?) : Msg?
      case msg
      when Nil then nil
      when ExecMsg
        callback = msg.callback
        ExecMsg.new(msg.argv) { |ok| address(id, callback.call(ok)) }
      else
        PaneMsg.new(id, msg)
      end
    end

    private def register(leaf : Leaf) : Nil
      leaf.id = @next_id
      @next_id += 1
      @leaves[leaf.id] = leaf
    end

    private def detach(node : Node) : Nil
      parent = node.parent
      node.parent = nil
      unless parent
        @root = nil if @root == node
        return
      end
      i = parent.children.index(node) || return
      parent.children.delete_at(i)
      return detach(parent) if parent.children.empty?
      if parent.is_a?(Stack)
        parent.active -= 1 if parent.active > i || parent.active >= parent.children.size
      elsif parent.children.all?(&.folded?)
        parent.children[Math.min(i, parent.children.size - 1)].folded = false
      end
    end

    private def replace(old : Node, node : Node) : Nil
      parent = old.parent
      old.folded = false
      node.parent = parent
      if parent
        parent.children[parent.children.index!(old)] = node
      else
        @root = node
      end
    end

    private def first_shown(node : Node) : Leaf?
      case node
      when Leaf  then node
      when Stack then node.children[node.active]?.try { |c| first_shown(c) }
      when Split
        {false, true}.each do |folded|
          node.children.each { |c| c.folded? == folded && (l = first_shown(c)) && return l }
        end
        nil
      end
    end

    # Places every node, then tells each pane whose size changed its new size.
    private def relayout : Cmd?
      @visible = [] of Leaf
      root = @root || return nil
      place(root, Rect.new(0, 0, @width, @height), @visible)
      if @zoomed && (f = @focused)
        f.rect = Rect.new(0, 0, @width, @height)
        @visible = [f]
      end
      cmds = [] of Cmd?
      @leaves.each_value do |l|
        # A folded pane keeps its size, so that its program sees no change.
        next if l.rect.empty? || l.folded?
        size = {l.rect.width, l.rect.height}
        next if @sizes[l.id]? == size
        @sizes[l.id] = size
        cmds << deliver(l, ResizeMsg.new(*size))
      end
      TUI.batch(cmds)
    end

    private def place(node : Node, rect : Rect, shown : Array(Leaf)) : Nil
      if node.folded?
        node.each_leaf(&.rect = Rect.new(rect.x, rect.y, 0, 0))
        node.rect = rect
        return
      end
      node.rect = rect
      case node
      when Leaf
        shown << node unless rect.empty?
      when Split
        rect = node.content
        row = node.axis.row?
        lengths = Panes.lengths(node.children.map { |c| c.folded? ? TITLE_ROW : c.size }, row ? rect.width : rect.height, node.separator)
        offset = 0
        node.children.each_with_index do |child, i|
          len = lengths[i]
          r = row ? Rect.new(rect.x + offset, rect.y, len, rect.height) : Rect.new(rect.x, rect.y + offset, rect.width, len)
          place(child, r, shown)
          offset += len + node.separator
        end
      when Stack
        inner = node.body
        hidden = [] of Leaf
        node.children.each_with_index { |c, i| place(c, inner, i == node.active ? shown : hidden) }
      end
    end

    # Returns the length of each of *sizes* in *total* cells, less *gap* cells between each two.
    #
    # When the minimums don't fit, the earlier sizes get theirs first.
    def self.lengths(sizes : Array(Size), total : Int32, gap : Int32 = 1) : Array(Int32)
      return [] of Int32 if sizes.empty?
      room = Math.max(0, total - gap * (sizes.size - 1))
      rest = room
      lengths = sizes.map do |s|
        len = s.min.clamp(0, rest)
        rest -= len
        len
      end
      sizes.each_with_index do |s, i|
        next if s.kind.fill?
        want = s.limit(s.kind.cells? ? s.value.to_i : (room * s.value).floor.to_i)
        grow = (want - lengths[i]).clamp(0, rest)
        lengths[i] += grow
        rest -= grow
      end
      rest = share(sizes, lengths, rest)
      (sizes.size - 1).downto(0) do |i|
        break if rest == 0
        max = sizes[i].max
        grow = max ? (Math.max(max, sizes[i].min) - lengths[i]).clamp(0, rest) : rest
        lengths[i] += grow
        rest -= grow
      end
      lengths
    end

    # Shares *rest* cells among the fills of *sizes* by weight, on top of the minimums already in *lengths*, and
    # returns the cells their maximums leave over. Each pass settles the fills a limit binds and shares again among
    # the others; settling only the side that is further off keeps the outcome independent of the order.
    private def self.share(sizes : Array(Size), lengths : Array(Int32), rest : Int32) : Int32
      open = sizes.each_index.select { |i| sizes[i].kind.fill? }.to_a
      pool = rest + open.sum { |i| lengths[i] }
      until open.empty?
        weight = open.sum { |i| sizes[i].value }
        left = pool
        off = 0
        shares = open.map_with_index do |i, n|
          len = n == open.size - 1 ? left : (weight > 0 ? (pool * sizes[i].value / weight).floor.to_i : 0)
          left -= len
          # The granted minimum, which is less than the wanted one when there is too little room.
          bound = Math.max(lengths[i], Math.min(len, sizes[i].max || len))
          off += bound - len
          {i, len, bound}
        end
        settled = shares.select { |(_, len, bound)| off == 0 || (off > 0 ? bound > len : bound < len) }
        settled.each do |(i, _, bound)|
          lengths[i] = bound
          pool -= bound
          open.delete(i)
        end
      end
      pool
    end

    private def draw(node : Node) : Array(String)
      r = node.rect
      return Panes.fit(title(@tab_style, "▸ #{node.title}", r.width), r.width, r.height) if node.folded?
      case node
      when Leaf
        Panes.fit(node.model.view, r.width, r.height)
      when Split
        draw_split(node)
      else
        stack = node.as(Stack)
        body = stack.children[stack.active]?.try { |c| draw(c) } || Panes.fit("", r.width, r.height)
        case stack.shown_titles
        in .tabs? then ([tab_bar(stack)] + body).first(r.height)
        in .rows? then title_rows(stack, 0..stack.active) + body + title_rows(stack, stack.active + 1..)
        in .none? then body
        end
      end
    end

    private def draw_split(node : Split) : Array(String)
      r = node.rect
      framed = node.framed?
      return Panes.fit("", r.width, r.height) if framed && (r.width < 2 || r.height < 2)
      style = node.frame_style || @divider_style
      f = node.frame
      width = node.inside.width
      joints = [] of Int32
      rules = [] of Int32
      if node.axis.column?
        body = column_body(node, rules)
      else
        body = row_body(node, style.render(framed ? f.left : "│"), joints)
      end
      unless framed
        rule = style.render("─" * width)
        rules.each { |y| body[y] = rule }
        return body
      end
      left = style.render(f.left)
      right = style.render(f.right)
      body.map! { |l| "#{left}#{l}#{right}" }
      rule = style.render(f.middle_left + f.top * width + f.middle_right)
      rules.each { |y| body[y] = rule }
      top = edge(f.top, f.top_left, f.top_right, f.middle_top, joints, width, heading(node, width), style)
      bottom = edge(f.bottom, f.bottom_left, f.bottom_right, f.middle_bottom, joints, width, node.caption, style)
      [top] + body + [bottom]
    end

    private def heading(node : Split, width : Int32) : String
      text = node.heading
      return "" if text.empty?
      text.includes?('\e') ? text : title(@tab_style, text, width - EDGE_ROOM - 1)
    end

    # Returns *text* as a title at most *width* cells wide, without round ends where they leave no room for the text.
    private def title(style : Style, text : String, width : Int32) : String
      return "" if width <= 0
      return style.render(Ansi.truncate(text, width)) if width < 3
      style.pill(Ansi.truncate(text, width - 2, "…"))
    end

    # Returns the lines inside the frame of the column *node*, adding the indexes of those the divider lines go on
    # to *rules*.
    private def column_body(node : Split, rules : Array(Int32)) : Array(String)
      inside = node.inside
      top, right, _, left = node.padding
      blank = " " * inside.width
      before = " " * left
      after = " " * right
      body = Array.new(top, blank)
      node.children.each_with_index do |c, i|
        if i > 0
          rules << body.size if node.ruled?
          node.separator.times { body << blank }
        end
        draw(c).each { |l| body << "#{before}#{l}#{after}" }
      end
      (inside.height - body.size).times { body << blank }
      rules.reject! { |y| y >= inside.height }
      body = body.first(inside.height)
      left + right > inside.width ? Panes.fit(body.join('\n'), inside.width, inside.height) : body
    end

    # Returns the lines inside the frame of the row *node*, with *bar* as its divider, adding the cells the dividers
    # are on to *joints*. The dividers run through the padding, so that they meet the frame.
    private def row_body(node : Split, bar : String, joints : Array(Int32)) : Array(String)
      inside = node.inside
      top, right, _, left = node.padding
      between = node.ruled? ? bar : " " * node.separator
      x = left
      node.children.each_with_index do |c, i|
        if i > 0
          joints << x if node.ruled?
          x += node.separator
        end
        x += c.rect.width
      end
      parts = node.children.map { |c| draw(c) }
      blanks = node.children.map { |c| " " * c.rect.width }
      before = " " * left
      after = " " * Math.max(right, inside.width - x)
      body = Array.new(inside.height) do |y|
        String.build do |io|
          io << before
          parts.each_with_index do |p, i|
            io << between if i > 0
            io << ((y >= top ? p[y - top]? : nil) || blanks[i])
          end
          io << after
        end
      end
      x + right > inside.width ? Panes.fit(body.join('\n'), inside.width, inside.height) : body
    end

    # The cells of a box edge that its text leaves free: two before it and one after it.
    private EDGE_ROOM = 3

    # Returns a box edge *width* cells wide between its corners, joined at *joints*, with *text* set in after two
    # cells. The edge touches the round ends of a title and keeps a space from other text, after it only if one fits.
    private def edge(fill : String, left : String, right : String, joint : String, joints : Array(Int32),
                     width : Int32, text : String, style : Style) : String
      room = Math.max(0, width - EDGE_ROOM)
      text = Ansi.truncate(text, room) if Ansi.width(text) > room
      used = 0
      String.build do |io|
        io << style.render(left)
        unless text.empty?
          io << (Style.pill_start?(text) ? style.render(fill * 2) : "#{style.render(fill)} ") << text << "\e[0m"
          used = Ansi.width(text) + 2
          unless Style.pill_end?(text) || used + 1 >= width
            io << ' '
            used += 1
          end
        end
        rest = String.build do |e|
          (used...width).each { |x| e << (joints.includes?(x) ? joint : fill) }
        end
        io << style.render(rest) << style.render(right)
      end
    end

    private def tab_bar(stack : Stack) : String
      text = String.build do |io|
        stack.children.each_with_index do |c, i|
          style = i == stack.active ? @active_tab_style : @tab_style
          io << style.pill(c.title)
        end
      end
      Panes.fit(text, stack.rect.width, 1).first
    end

    private def title_rows(stack : Stack, range : Range) : Array(String)
      stack.children[range].map do |c|
        open = c.same?(stack.children[stack.active])
        width = stack.rect.width
        text = open ? title(@active_tab_style, "▾ #{c.title}", width) : title(@tab_style, "▸ #{c.title}", width)
        Panes.fit(text, width, 1).first
      end
    end

    # Returns *view* as *height* lines of *width* cells, cut or padded, each ending its styles.
    def self.fit(view : String, width : Int32, height : Int32) : Array(String)
      lines = view.split('\n')
      Array.new(Math.max(0, height)) do |i|
        line = lines[i]? || ""
        w = Ansi.width(line)
        if w > width
          line = Ansi.truncate(line, width)
          w = Ansi.width(line)
        end
        pad = " " * Math.max(0, width - w)
        line.includes?('\e') ? "#{line}\e[0m#{pad}" : line + pad
      end
    end
  end
end
