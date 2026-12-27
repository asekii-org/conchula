module Conchula::Widgets
  # A labelled button, drawn in the style of its state.
  #
  # ```
  # button = Conchula::Widgets::Button.new("Save")
  # button.focused = true
  # button.view
  # ```
  #
  # Several buttons side by side go in a `ButtonRow`, which handles the focus and the mouse.
  class Button
    # The looks of a button. *hovered* lays its colors and text attributes over the style of the button's state;
    # its padding, margins and border have no effect.
    record Styles,
      normal : Style = Style.new.background("235").foreground("254").padding(0, 3).margin(0, 1),
      focused : Style = Style.new.background("212").foreground("230").padding(0, 3).margin(0, 1),
      disabled : Style = Style.new.background("235").foreground("240").padding(0, 3).margin(0, 1),
      hovered : Style = Style.new.underline

    property text : String
    property styles : Styles
    property? focused : Bool = false
    property? disabled : Bool = false
    # Whether the pointer is over the button.
    property? hovered : Bool = false

    def initialize(@text : String, @styles : Styles = Styles.new)
    end

    def view : String
      style.render(@text)
    end

    # Returns the width in cells, margins included.
    def width : Int32
      Style.lines(view)[1]
    end

    # Returns the height in rows, margins included.
    def height : Int32
      Style.lines(view)[0].size
    end

    # Returns whether the cell at column *x* and row *y* of the view is on the button. The margins aren't, and
    # nothing is while the button is disabled.
    def hit?(x : Int32, y : Int32) : Bool
      return false if disabled?
      style = self.style
      lines, width = Style.lines(style.render(@text))
      (style.margin_left...(width - style.margin_right)).includes?(x) &&
        (style.margin_top...(lines.size - style.margin_bottom)).includes?(y)
    end

    private def style : Style
      return @styles.disabled if disabled?
      style = focused? ? @styles.focused : @styles.normal
      hovered? ? light(style) : style
    end

    # Only what can't change the button's size is taken from the hover style.
    private def light(style : Style) : Style
      hover = @styles.hovered
      hover.foreground.try { |color| style = style.foreground(color) }
      hover.background.try { |color| style = style.background(color) }
      {% for flag in %w(bold italic underline reverse blink faint strikethrough) %}
        style = style.{{flag.id}} if hover.{{flag.id}}?
      {% end %}
      style
    end
  end

  # Buttons side by side, of which at most one has the focus.
  #
  # ```
  # row = Conchula::Widgets::ButtonRow.new(%w(Save Discard Cancel))
  # row.focus_next
  # row.focus # => 1
  # ```
  class ButtonRow
    getter buttons : Array(Button)

    @press = TUI::Press(Int32).new
    @hover = TUI::Hover(Int32).new

    # Focuses the first button that isn't disabled.
    def initialize(@buttons : Array(Button))
      focus_next unless focus
    end

    # :ditto:
    def self.new(texts : Array(String), styles : Button::Styles = Button::Styles.new) : self
      new(texts.map { |text| Button.new(text, styles) })
    end

    # Returns the index of the focused button, or nil if none is.
    def focus : Int32?
      @buttons.index(&.focused?)
    end

    # Focuses the button at *index* unless it is disabled, or none with nil.
    def focus=(index : Int32?) : Int32?
      return index if index && @buttons[index].disabled?
      @buttons.each_with_index { |button, i| button.focused = i == index }
      index
    end

    # Focuses the next button that isn't disabled, going on from the last to the first.
    def focus_next : Nil
      step(focus || -1, 1)
    end

    # Focuses the previous button that isn't disabled, going on from the first to the last.
    def focus_previous : Nil
      step(focus || 0, -1)
    end

    # Handles a mouse event at a cell of the view and returns the index of the button it clicked, which gets the
    # focus. A click is a press and a release of the left button on the same button.
    #
    # Buttons light up under the pointer if the program was started with `hover: true`.
    def update(msg : TUI::MouseMsg) : Int32?
      index = button_at(msg.x, msg.y)
      unless @hover.handle(msg, index).ignored?
        @buttons.each_with_index { |button, i| button.hovered = i == index }
      end
      return nil unless @press.handle(msg, index).clicked?
      self.focus = index
    end

    # Returns the index of the button at column *x* and row *y* of the view, or nil if none is there.
    def button_at(x : Int32, y : Int32) : Int32?
      @buttons.each_with_index do |button, i|
        return i if button.hit?(x, y)
        x -= button.width
      end
      nil
    end

    def view : String
      Conchula.join_horizontal(Pos::LEFT, @buttons.map(&.view))
    end

    private def step(from : Int32, by : Int32) : Nil
      (1..@buttons.size).each do |n|
        index = (from + by * n) % @buttons.size
        return self.focus = index unless @buttons[index].disabled?
      end
    end
  end
end
