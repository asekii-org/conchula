module Conchula::Widgets
  # Splits a list into pages and draws the page indicator.
  class Paginator
    enum Kind
      Arabic
      Dots
    end

    property kind : Kind = Kind::Arabic
    property page : Int32 = 0
    property per_page : Int32 = 1
    property total_pages : Int32 = 1
    property active_dot : String = "•"
    property inactive_dot : String = "○"

    # Sets the page count for *items* items; a count below 1 keeps the current one.
    def total_items=(items : Int32) : Nil
      return if items < 1
      @total_pages = (items + @per_page - 1) // @per_page
    end

    # Returns the start and end indices of the current page within *total* items.
    def slice_bounds(total : Int32) : {Int32, Int32}
      start = @page * @per_page
      {start, Math.min(start + @per_page, total)}
    end

    def items_on_page(total : Int32) : Int32
      return 0 if total < 1
      start, stop = slice_bounds(total)
      stop - start
    end

    def prev_page : Nil
      @page -= 1 if @page > 0
    end

    def next_page : Nil
      @page += 1 unless last_page?
    end

    def last_page? : Bool
      @page == @total_pages - 1
    end

    def view : String
      case @kind
      in .dots?
        String.build do |io|
          @total_pages.times { |i| io << (i == @page ? @active_dot : @inactive_dot) }
        end
      in .arabic?
        "#{@page + 1}/#{@total_pages}"
      end
    end
  end
end
