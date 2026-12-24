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
  end

  # The share of a `Split` a node takes: a number of cells, a ratio of the room, or a weighted part of what is left.
  struct Size
    enum Kind
      Cells
      Ratio
      Fill
    end

    getter kind : Kind
    getter value : Float64

    def initialize(@kind : Kind, @value : Float64)
    end

    # Returns a size of *n* cells.
    def self.cells(n : Int32) : Size
      new(Kind::Cells, n.to_f)
    end

    # Returns a size of *share* (0 to 1) of the room.
    def self.ratio(share : Float64) : Size
      new(Kind::Ratio, share)
    end

    # Returns a size taking *weight* parts of the room the other sizes leave.
    def self.fill(weight : Float64 = 1.0) : Size
      new(Kind::Fill, weight)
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
    getter parent : Node?
    # :nodoc:
    property rect = Rect.new(0, 0, 0, 0)

    def initialize(@size : Size)
    end

    # Returns the name shown in a `Stack`'s tab bar.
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
    def parent=(@parent : Node?) : Nil
    end
  end

  # A pane: a named `Model` drawn in its own rectangle.
  class Leaf < Node
    getter name : String
    getter model : Model
    # Whether `ctrl+space x` may close the pane.
    property? closable : Bool
    getter? focused = false
    # :nodoc:
    property id = -1

    def initialize(@name : String, @model : Model, size : Size = Size.fill, *, @closable : Bool = true)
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

  # Children laid out along an `Axis`, with a one-cell divider between each two, optionally inside a box.
  class Split < Node
    getter axis : Axis
    getter children : Array(Node)
    # The box drawn around the children; with one, the dividers join its edges.
    property frame : Border
    # The text set into the top edge of the `#frame`.
    property heading : String = ""
    # The text set into the bottom edge of the `#frame`; it may carry styles.
    property caption : String = ""
    # The style of the `#frame` and dividers, or nil for the `Panes#divider_style`.
    property frame_style : Style? = nil

    def initialize(@axis : Axis, @children : Array(Node), size : Size = Size.fill, *, @frame : Border = Border::NONE)
      super(size)
      @children.each(&.parent = self)
    end

    def framed? : Bool
      !@frame.none?
    end

    def title : String
      @children.first?.try(&.title) || ""
    end

    def collect(into : Array(Leaf)) : Nil
      @children.each(&.collect(into))
    end
  end

  # Children sharing one rectangle, the `#active` one shown, under a tab bar when there are several.
  class Stack < Node
    getter children : Array(Node)
    property active = 0
    property? tabs : Bool

    def initialize(@children : Array(Node), size : Size = Size.fill, *, @tabs : Bool = true)
      super(size)
      @children.each(&.parent = self)
    end

    def title : String
      @children[@active]?.try(&.title) || ""
    end

    def collect(into : Array(Leaf)) : Nil
      @children.each(&.collect(into))
    end

    # :nodoc:
    def bar? : Bool
      @tabs && @children.size > 1
    end
  end

  # Returns a `Leaf` showing *model* under *name*.
  def self.pane(name : String, model : Model, size : Size = Size.fill, *, closable : Bool = true) : Leaf
    Leaf.new(name, model, size, closable: closable)
  end

  # Returns a `Split` laying *nodes* out side by side, inside *frame* titled *heading*.
  def self.row(*nodes : Node, size : Size = Size.fill, frame : Border = Border::NONE, heading : String = "") : Split
    Split.new(Axis::Row, nodes.to_a.map(&.as(Node)), size, frame: frame).tap(&.heading = heading)
  end

  # Returns a `Split` laying *nodes* out one above the other, inside *frame* titled *heading*.
  def self.column(*nodes : Node, size : Size = Size.fill, frame : Border = Border::NONE, heading : String = "") : Split
    Split.new(Axis::Column, nodes.to_a.map(&.as(Node)), size, frame: frame).tap(&.heading = heading)
  end

  # Returns a `Stack` of *nodes*.
  def self.stack(*nodes : Node, size : Size = Size.fill, tabs : Bool = true) : Stack
    Stack.new(nodes.to_a.map(&.as(Node)), size, tabs: tabs)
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
  # z                 zoom the focused pane to the whole screen and back
  # x                 close the focused pane
  # ctrl+space        send ctrl+space to the focused pane
  # ```
  class Panes < Model
    PREFIX = "ctrl+@"

    enum Command
      Left
      Down
      Up
      Right
      Next
      Previous
      NextTab
      PreviousTab
      Zoom
      Close
      SendPrefix
    end

    COMMANDS = {
      "h" => Command::Left, "left" => Command::Left, "j" => Command::Down, "down" => Command::Down,
      "k" => Command::Up, "up" => Command::Up, "l" => Command::Right, "right" => Command::Right,
      "o" => Command::Next, "tab" => Command::Next, "O" => Command::Previous, "shift+tab" => Command::Previous,
      "n" => Command::NextTab, "p" => Command::PreviousTab, "z" => Command::Zoom, "x" => Command::Close,
      PREFIX => Command::SendPrefix,
    }

    getter root : Node?
    getter focused : Leaf?
    # Whether `ctrl+space` was pressed and the next key is a pane command.
    getter? pending = false
    getter? zoomed = false
    getter width = 0
    getter height = 0
    property divider_style : Style = Style.new.foreground("240")
    property tab_style : Style = Style.new.foreground("245")
    property active_tab_style : Style = Style.new.foreground("212").bold

    @leaves = {} of Int32 => Leaf
    @visible = [] of Leaf
    @sizes = {} of Int32 => {Int32, Int32}
    @capture : Leaf? = nil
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

    # Gives *leaf* the keys, showing the tab it is in, and returns the commands its resize needs.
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
        parent.children.insert(parent.children.index!(target) + 1, node)
        node.parent = parent
      elsif target.is_a?(Split) && target.axis == axis && beside.nil?
        target.children << node
        node.parent = target
      else
        split = Split.new(axis, [] of Node, target.size)
        replace(target, split)
        target.size = Size.fill
        split.children << target << node
        target.parent = split
        node.parent = split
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
        stack = Stack.new([] of Node, over.size, tabs: false)
        replace(over, stack)
        over.size = Size.fill
        stack.children << over
        over.parent = stack
      end
      stack.children << node
      node.parent = stack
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

    def init : Cmd?
      TUI.batch(leaves.map { |l| wrap(l, l.model.init) })
    end

    def update(msg : Msg) : Cmd?
      case msg
      when PaneMsg   then routed(msg)
      when ResizeMsg then resize(msg.width, msg.height)
      when KeyMsg    then key(msg)
      when MouseMsg  then mouse(msg)
      else                @focused.try { |l| deliver(l, msg) }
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
      lines.join('\n')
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

    private def mouse(msg : MouseMsg) : Cmd?
      if leaf = @capture
        @capture = nil if msg.release?
        return deliver(leaf, local(msg, leaf))
      end
      leaf = @visible.find(&.rect.contains?(msg.x, msg.y))
      unless leaf
        return tab_click(msg) if !msg.release? && !msg.motion? && !msg.wheel?
        return nil
      end
      return nil if msg.motion?
      cmds = [] of Cmd?
      if !msg.wheel? && !msg.release?
        cmds << focus(leaf)
        @capture = leaf
      end
      cmds << deliver(leaf, local(msg, leaf))
      TUI.batch(cmds)
    end

    private def local(msg : MouseMsg, leaf : Leaf) : MouseMsg
      MouseMsg.new(msg.button, msg.x - leaf.rect.x, msg.y - leaf.rect.y, release: msg.release?, shift: msg.shift?,
        alt: msg.alt?, ctrl: msg.ctrl?, motion: msg.motion?)
    end

    # Switches to the tab clicked in a stack's tab bar.
    private def tab_click(msg : MouseMsg) : Cmd?
      return nil if @zoomed
      stack = find_stack(@root, msg.x, msg.y) || return nil
      x = stack.rect.x
      stack.children.each_with_index do |child, i|
        w = tab_label(child).size
        if msg.x < x + w
          shown = first_shown(child) || return nil
          return focus(shown)
        end
        x += w
      end
      nil
    end

    private def find_stack(node : Node?, x : Int32, y : Int32) : Stack?
      case node
      when Stack
        return node if node.bar? && y == node.rect.y && node.rect.contains?(x, y)
        find_stack(node.children[node.active]?, x, y)
      when Split
        node.children.each { |c| (s = find_stack(c, x, y)) && return s }
        nil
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
      return -> { PaneMsg.new(id, QuitMsg.new).as(Msg?) } if cmd == QUIT
      return -> { PaneMsg.new(id, InterruptMsg.new).as(Msg?) } if cmd == INTERRUPT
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
      case parent
      when Nil
        @root = nil if @root == node
      when Split, Stack
        i = parent.children.index(node) || return
        parent.children.delete_at(i)
        if parent.is_a?(Stack)
          parent.active -= 1 if parent.active > i || parent.active >= parent.children.size
          parent.active = 0 if parent.active < 0
        end
        detach(parent) if parent.children.empty?
      end
    end

    private def replace(old : Node, node : Node) : Nil
      parent = old.parent
      node.parent = parent
      case parent
      when Nil          then @root = node
      when Split, Stack then parent.children[parent.children.index!(old)] = node
      end
    end

    private def first_shown(node : Node) : Leaf?
      case node
      when Leaf  then node
      when Stack then node.children[node.active]?.try { |c| first_shown(c) }
      when Split then node.children.each { |c| (l = first_shown(c)) && return l }; nil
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
        next if l.rect.empty?
        size = {l.rect.width, l.rect.height}
        next if @sizes[l.id]? == size
        @sizes[l.id] = size
        cmds << deliver(l, ResizeMsg.new(*size))
      end
      TUI.batch(cmds)
    end

    private def place(node : Node, rect : Rect, shown : Array(Leaf)) : Nil
      node.rect = rect
      case node
      when Leaf
        shown << node unless rect.empty?
      when Split
        rect = Rect.new(rect.x + 1, rect.y + 1, Math.max(0, rect.width - 2), Math.max(0, rect.height - 2)) if node.framed?
        row = node.axis.row?
        lengths = Panes.lengths(node.children.map(&.size), row ? rect.width : rect.height)
        offset = 0
        node.children.each_with_index do |child, i|
          len = lengths[i]
          r = row ? Rect.new(rect.x + offset, rect.y, len, rect.height) : Rect.new(rect.x, rect.y + offset, rect.width, len)
          place(child, r, shown)
          offset += len + 1
        end
      when Stack
        bar = node.bar? ? 1 : 0
        inner = Rect.new(rect.x, rect.y + bar, rect.width, Math.max(0, rect.height - bar))
        hidden = [] of Leaf
        node.children.each_with_index { |c, i| place(c, inner, i == node.active ? shown : hidden) }
      end
    end

    # Returns the length of each of *sizes* in *total* cells, less a one-cell divider between each two.
    def self.lengths(sizes : Array(Size), total : Int32) : Array(Int32)
      room = Math.max(0, total - (sizes.size - 1))
      lengths = Array.new(sizes.size, 0)
      rest = room
      sizes.each_with_index do |s, i|
        len = case s.kind
              when .cells? then s.value.to_i
              when .ratio? then (room * s.value).floor.to_i
              else              next
              end
        lengths[i] = len.clamp(0, rest)
        rest -= lengths[i]
      end
      fills = sizes.each_index.select { |i| sizes[i].kind.fill? }.to_a
      if fills.empty?
        lengths[-1] += rest unless lengths.empty?
        return lengths
      end
      weight = fills.sum { |i| sizes[i].value }
      left = rest
      fills.each_with_index do |i, n|
        len = n == fills.size - 1 ? left : (weight > 0 ? (rest * sizes[i].value / weight).floor.to_i : 0)
        lengths[i] = len
        left -= len
      end
      lengths
    end

    private def draw(node : Node) : Array(String)
      r = node.rect
      case node
      when Leaf
        Panes.fit(node.model.view, r.width, r.height)
      when Split
        draw_split(node)
      else
        stack = node.as(Stack)
        body = stack.children[stack.active]?.try { |c| draw(c) } || Panes.fit("", r.width, r.height)
        stack.bar? ? [tab_bar(stack)] + body : body
      end
    end

    private def draw_split(node : Split) : Array(String)
      style = node.frame_style || @divider_style
      framed = node.framed?
      f = node.frame
      parts = node.children.map { |c| draw(c) }
      r = node.rect
      inner_w = framed ? Math.max(0, r.width - 2) : r.width
      inner_h = framed ? Math.max(0, r.height - 2) : r.height
      if node.axis.column?
        line = framed ? style.render(f.middle_left + f.top * inner_w + f.middle_right) : style.render("─" * inner_w)
        side = ->(l : String) { framed ? "#{style.render(f.left)}#{l}#{style.render(f.right)}" : l }
        body = [] of String
        parts.each_with_index do |p, i|
          body << line if i > 0
          p.each { |l| body << side.call(l) }
        end
        joints = [] of Int32
      else
        bar = style.render(framed ? f.left : "│")
        joints = [] of Int32
        x = 0
        node.children.each_with_index do |c, i|
          joints << x if i > 0
          x += c.rect.width + 1
        end
        joints.map! { |j| j - 1 }
        body = (0...inner_h).map do |y|
          l = String.build do |io|
            parts.each_with_index do |p, i|
              io << bar if i > 0
              io << (p[y]? || " " * node.children[i].rect.width)
            end
          end
          framed ? "#{style.render(f.left)}#{l}#{style.render(f.right)}" : l
        end
      end
      return body unless framed && r.height >= 2 && r.width >= 2
      top = edge(f.top, f.top_left, f.top_right, f.middle_top, joints, inner_w, node.heading.empty? ? "" : " #{node.heading} ", style)
      bottom = edge(f.bottom, f.bottom_left, f.bottom_right, f.middle_bottom, joints, inner_w, node.caption.empty? ? "" : " #{node.caption} ", style)
      [top] + body + [bottom]
    end

    # Returns a box edge *width* cells wide between its corners, joined at *joints*, with *text* set in after one
    # cell.
    private def edge(fill : String, left : String, right : String, joint : String, joints : Array(Int32),
                     width : Int32, text : String, style : Style) : String
      text = Ansi.truncate(text, Math.max(0, width - 2)) if Ansi.width(text) > width - 2
      used = text.empty? ? 0 : Ansi.width(text) + 1
      String.build do |io|
        io << style.render(left)
        unless text.empty?
          io << style.render(fill) << text << "\e[0m"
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
          io << style.render(tab_label(c))
        end
      end
      Panes.fit(text, stack.rect.width, 1).first
    end

    private def tab_label(node : Node) : String
      " #{node.title} "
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
