module Conchula::TUI
  # Pairs the press and release of the left button into clicks.
  #
  # A click counts on release, so that the release report is read before a prompt closes instead of landing in the shell.
  class ClickTracker
    @pressed : Int32? = nil

    # Returns true when *msg* releases the left button on the *target* where it was pressed.
    #
    # *target* numbers what is under the pointer, by default its row; nil is nothing to click.
    def click?(msg : MouseMsg, target : Int32? = msg.y) : Bool
      return false if msg.motion?
      pressed, @pressed = @pressed, nil
      return !pressed.nil? && pressed == target if msg.release?
      @pressed = target if msg.button.left?
      false
    end
  end
end
