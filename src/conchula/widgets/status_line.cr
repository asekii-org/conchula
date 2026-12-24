module Conchula::Widgets
  # One row of short texts, set at the left, in the center and at the right.
  #
  # ```
  # line = Conchula::Widgets::StatusLine.new(
  #   left: [Conchula::Widgets::StatusLine::Segment.new("~/src")],
  #   right: [Conchula::Widgets::StatusLine::Segment.new("main")])
  # line.view(20) # => "~/src           main"
  # ```
  #
  # When the row is too narrow, segments with a `Segment#least` width are cut down to it. If that isn't enough, the
  # segments of the lowest priority go first, and the last one left is cut.
  class StatusLine
    # The end at which a segment that doesn't fit is cut.
    enum Cut
      Start
      End
    end

    # A styled text of the line. A segment with an empty text isn't shown, and one with a *least* width may be cut down
    # to it to keep the others. A *pill* is drawn with `Style#pill`.
    record Segment, text : String, style : Style = Style.new, priority : Int32 = 0, cut : Cut = Cut::End,
      least : Int32? = nil, pill : Bool = false do
      def view : String
        pill ? style.pill(text) : style.render(text.tr("\r\n", "  "))
      end

      # Returns the width in cells, padding and round ends included.
      def width : Int32
        Ansi.width(view)
      end

      # Returns how many cells can be cut off to keep other segments.
      def slack : Int32
        (least = @least) ? Math.max(width - least, 0) : 0
      end

      # Returns the segment cut to *width* cells.
      def fit(width : Int32) : Segment
        excess = self.width - width
        return self if excess <= 0
        room = Ansi.width(text) - excess
        return copy_with(text: "") if room <= 0
        cut = self.cut.start? ? Ansi.truncate_left(text, excess + 1, "…") : Ansi.truncate(text, room, "…")
        copy_with(text: cut)
      end
    end

    property left : Array(Segment)
    property center : Array(Segment)
    property right : Array(Segment)
    # What the gaps between the three groups are drawn with, one cell wide.
    property fill : String
    property fill_style : Style

    def initialize(@left = [] of Segment, @center = [] of Segment, @right = [] of Segment,
                   @fill : String = " ", @fill_style : Style = Style.new)
    end

    # Returns the line, never wider than *width*, or as short as its segments allow without one.
    def view(width : Int32? = nil) : String
      groups = [@left, @center, @right].map(&.reject(&.text.empty?))
      return groups.reject(&.empty?).join(' ') { |group| render(group) } unless width
      return "" if width <= 0
      fit(groups, width)
      Ansi.truncate(arrange(groups.map { |group| render(group) }, width), width)
    end

    private def render(group : Array(Segment)) : String
      String.build do |io|
        before = ""
        group.each do |segment|
          text = segment.view
          gap(io, 1, before, text) unless before.empty?
          io << text
          before = text
        end
      end
    end

    private def fit(groups : Array(Array(Segment)), width : Int32) : Nil
      until total(groups) <= width
        segments = groups.flatten
        excess = total(groups) - width
        return shrink(groups, excess) if segments.sum(&.slack) >= excess
        if segments.size == 1
          groups.each(&.map!(&.fit(width)))
          return
        end
        lowest = segments.min_of(&.priority)
        group = groups.reverse.find! { |segs| segs.any? { |segment| segment.priority == lowest } }
        group.delete_at(group.rindex! { |segment| segment.priority == lowest })
      end
    end

    # Cuts *excess* cells off the segments that allow it, the lowest priority first.
    private def shrink(groups : Array(Array(Segment)), excess : Int32) : Nil
      groups.flatten.select { |segment| segment.slack > 0 }.map(&.priority).uniq!.sort!.each do |priority|
        groups.each(&.map! do |segment|
          next segment unless excess > 0 && segment.priority == priority && segment.slack > 0
          cut = segment.fit(segment.width - Math.min(segment.slack, excess))
          excess -= segment.width - cut.width
          cut
        end)
      end
    end

    private def total(groups : Array(Array(Segment))) : Int32
      segments = groups.flatten
      segments.sum(&.width) + Math.max(segments.size - 1, 0)
    end

    private def arrange(texts : Array(String), width : Int32) : String
      left, center, right = texts.map { |text| Ansi.width(text) }
      first = left > 0 ? left + 1 : 0
      last = (right > 0 ? width - right - 1 : width) - center
      starts = {0, ((width - center) // 2).clamp(first, Math.max(first, last)), width - right}
      String.build do |io|
        x = 0
        before = ""
        texts.each_with_index do |text, i|
          next if text.empty?
          gap(io, starts[i] - x, before, text)
          io << text
          before = text
          x = starts[i] + Ansi.width(text)
        end
      end
    end

    # Writes the *width* cells between *before* and *after*. The fill touches the round ends of a pill and the start
    # of the line, and keeps a space from other text.
    private def gap(io : IO, width : Int32, before : String, after : String) : Nil
      return if width <= 0
      return io << " " * width if @fill == " "
      left = before.empty? || Style.pill_end?(before) ? 0 : 1
      right = Style.pill_start?(after) ? 0 : 1
      cells = width - left - right
      return io << " " * width if cells <= 0
      io << " " * left << @fill_style.render(@fill * cells) << " " * right
    end
  end
end
