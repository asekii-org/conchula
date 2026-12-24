module Conchula::Widgets
  # The undo and redo steps of an editor.
  #
  # Lines are shared between the states, so an editor must replace a line to change it, never write into it.
  class EditHistory
    LIMIT = 500

    # What an edit does; edits of one kind that follow each other undo together, except `Other`.
    enum Kind
      Type
      Delete
      Other
    end

    # The lines of an editor and the position of its cursor.
    record State, lines : Array(Array(Char)), row : Int32, col : Int32 do
      # Returns whether *other* holds the same text, wherever its cursor is.
      def same_text?(other : State) : Bool
        return false unless lines.size == other.lines.size
        lines.each_with_index.all? { |line, i| line.same?(other.lines[i]) || line == other.lines[i] }
      end

      # Returns whether *other* has its cursor at the same place.
      def same_cursor?(other : State) : Bool
        row == other.row && col == other.col
      end
    end

    @undo = Deque(State).new
    @redo = [] of State
    # The kind of the last edit and the state it left, while a next edit can still join it.
    @last : {Kind, State}? = nil

    # Records the edit of *kind* that turned *before* into *after*; does nothing when the text is the same.
    #
    # With *split* the edit starts a new step even when it follows one of its kind.
    def record(kind : Kind, before : State, after : State, *, split : Bool = false) : Nil
      return if before.same_text?(after)
      last = @last
      joins = !split && !kind.other? && last && last[0] == kind && last[1].same_cursor?(before)
      unless joins
        @undo.push(before)
        @undo.shift if @undo.size > LIMIT
      end
      @redo.clear
      @last = {kind, after}
    end

    # Returns the state before the last step, or nil when there is none; *current* is what `#redo` returns to.
    def undo(current : State) : State?
      state = @undo.pop? || return nil
      @redo.push(current)
      @last = nil
      state
    end

    # Returns the state the last `#undo` left, or nil when there is none; *current* is what `#undo` returns to.
    def redo(current : State) : State?
      state = @redo.pop? || return nil
      @undo.push(current)
      @last = nil
      state
    end

    # Forgets every step.
    def clear : Nil
      @undo.clear
      @redo.clear
      @last = nil
    end
  end
end
