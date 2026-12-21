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

    @buf = Bytes.new(65_536)
    @carry = Bytes.empty

    # Returns the output on the master that arrives within a moment of the next, or nil once the terminal closes.
    # A character cut off at the end waits for the next read.
    def read_text : String?
      io = @master
      n = begin
        io.read(@buf)
      rescue IO::Error
        0
      end
      return nil if n == 0
      total = n
      io.read_timeout = 15.milliseconds
      begin
        while total < @buf.size - 4096
          m = io.read(@buf[total..])
          break if m == 0
          total += m
        end
      rescue IO::Error
      ensure
        io.read_timeout = nil
      end
      bytes = @carry.empty? ? @buf[0, total] : Bytes.new(@carry.size + total).tap do |b|
        @carry.copy_to(b)
        @buf[0, total].copy_to(b + @carry.size)
      end
      keep = Pty.incomplete(bytes)
      @carry = bytes[bytes.size - keep, keep].dup
      String.new(bytes[0, bytes.size - keep]).scrub
    end

    # Returns how many bytes at the end of *bytes* start a UTF-8 character that has not ended.
    def self.incomplete(bytes : Bytes) : Int32
      back = 1
      while back <= Math.min(3, bytes.size)
        b = bytes[bytes.size - back]
        if b & 0xC0 != 0x80
          need = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : b >= 0xC0 ? 2 : 1
          return need > back ? back : 0
        end
        back += 1
      end
      0
    end

    def close : Nil
      @slave.close unless @slave.closed?
      @master.close unless @master.closed?
    end
  end
end
