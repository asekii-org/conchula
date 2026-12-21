module Gum::Term
  @[Link("util")]
  lib LibPty
    TIOCSWINSZ = 0x5414_u64

    fun openpty(amaster : Int32*, aslave : Int32*, name : UInt8*, termp : Void*, winp : LibTerm::Winsize*) : Int32
  end

  # A pseudo-terminal pair: the child writes to `#slave`, the parent reads `#master`.
  class Pty
    getter master : IO::FileDescriptor
    getter slave : IO::FileDescriptor

    # Opens a pseudo-terminal sized *cols* by *rows*; raises `Gum::Error` when the system has none left.
    def initialize(cols : Int32, rows : Int32)
      ws = LibTerm::Winsize.new
      ws.col = cols.to_u16
      ws.row = rows.to_u16
      if LibPty.openpty(out m, out s, nil, nil, pointerof(ws)) != 0
        raise Error.new("could not open pty: #{Errno.value.message}")
      end
      # Without blocking, reading the master in a fiber leaves the other fibers running.
      IO::FileDescriptor.set_blocking(m, false)
      @master = IO::FileDescriptor.new(m)
      @slave = IO::FileDescriptor.new(s)
      @master.close_on_exec = true
      @slave.close_on_exec = true
    end

    # Tells the programs on the terminal that it is now *cols* by *rows*.
    def resize(cols : Int32, rows : Int32) : Nil
      ws = LibTerm::Winsize.new
      ws.col = cols.to_u16
      ws.row = rows.to_u16
      LibTerm.ioctl(@master.fd, LibPty::TIOCSWINSZ, pointerof(ws))
    end

    # Opens a pseudo-terminal the size of the terminal on *io*, or nil when *io* is no terminal.
    def self.like(io : IO::FileDescriptor) : Pty?
      cols, rows = Term.size(io) || return nil
      new(cols, rows)
    end

    def close : Nil
      @slave.close unless @slave.closed?
      @master.close unless @master.closed?
    end
  end
end
