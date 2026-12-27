require "tuiutil"

# The program loop of `TUIUtil`, bound to the host and key map of `Conchula.context`.
module Conchula::TUI
  include TUIUtil

  # Quits the program.
  QUIT = TUIUtil::QUIT

  # Aborts the program.
  INTERRUPT = TUIUtil::INTERRUPT

  # Returns a command that runs *cmds* at the same time, or nil when there are none.
  def self.batch(cmds : Enumerable(Cmd?)) : Cmd?
    TUIUtil.batch(cmds)
  end

  # :ditto:
  def self.batch(*cmds : Cmd?) : Cmd?
    TUIUtil.batch(cmds)
  end

  # Returns a command that sends the message *block* returns after *span*.
  def self.tick(span : Time::Span, &block : -> Msg?) : Cmd
    TUIUtil.tick(span, &block)
  end

  # The keys `--map` replaces by other keys.
  class KeyMap < TUIUtil::KeyMap
    # Returns the map the `--map` values *entries* describe.
    #
    # Raises `Conchula::Error` when an entry has no `=` or names no key.
    def self.parse(entries : Enumerable(String)) : self
      super
    rescue ex : TUIUtil::Error
      raise Conchula::Error.new("--map: #{ex.message}")
    end
  end

  # Runs a model with the key map of the current context, in the context's host when it has one.
  class Program < TUIUtil::Program
    def initialize(model : Model, **options)
      super(model, **options, key_map: Conchula.context.key_map)
    end

    def host : Host?
      Conchula.context.host
    end
  end
end
