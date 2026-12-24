require "socket"

{% if flag?(:darwin) %}
  # :nodoc:
  lib LibC
    struct Msghdr
      msg_name : Void*
      msg_namelen : UInt32
      msg_iov : Iovec*
      msg_iovlen : Int32
      msg_control : Void*
      msg_controllen : UInt32
      msg_flags : Int32
    end

    fun recvmsg(fd : Int32, msg : Msghdr*, flags : Int32) : SSizeT
  end
{% end %}

module Conchula::Term
  # The control message header: `cmsg_len` is a `size_t` on Linux and a `socklen_t` on Darwin, which also aligns
  # to 4 bytes instead of 8.
  {% if flag?(:darwin) %}
    private CMSG_LEN_SIZE =      4
    private CMSG_ALIGN    =      4
    private SOL_SOCKET    = 0xffff
  {% else %}
    private CMSG_LEN_SIZE = 8
    private CMSG_ALIGN    = 8
    private SOL_SOCKET    = 1
  {% end %}
  private CMSG_HEADER = (CMSG_LEN_SIZE + 8 + CMSG_ALIGN - 1) & ~(CMSG_ALIGN - 1)
  private SCM_RIGHTS  = 1

  # Returns the next bytes from *socket* and the file descriptors sent with them, or nil at the end of the stream.
  #
  # The descriptors are the caller's to close; they do not survive `exec`.
  def self.receive_fds(socket : Socket, max : Int32 = 4) : {Bytes, Array(Int32)}?
    buffer = Bytes.new(65_536)
    control = Bytes.new(CMSG_HEADER + 4 * max + CMSG_ALIGN)
    loop do
      iov = LibC::Iovec.new(iov_base: buffer.to_unsafe.as(Void*), iov_len: buffer.size)
      header = LibC::Msghdr.new
      header.msg_iov = pointerof(iov)
      header.msg_iovlen = 1
      header.msg_control = control.to_unsafe.as(Void*)
      header.msg_controllen = control.size
      n = LibC.recvmsg(socket.fd, pointerof(header), 0)
      if n < 0
        if Errno.value.in?(Errno::EAGAIN, Errno::EWOULDBLOCK)
          Crystal::EventLoop.current.wait_readable(socket)
          next
        end
        raise IO::Error.from_errno("recvmsg")
      end
      fds = control_fds(control[0, header.msg_controllen.to_i])
      fds.each { |fd| LibC.fcntl(fd, LibC::F_SETFD, LibC::FD_CLOEXEC) }
      return nil if n == 0 && fds.empty?
      return {buffer[0, n], fds}
    end
  end

  private def self.control_fds(control : Bytes) : Array(Int32)
    fds = [] of Int32
    offset = 0
    while offset + CMSG_HEADER <= control.size
      ptr = control.to_unsafe + offset
      length = {% if flag?(:darwin) %} ptr.as(UInt32*).value.to_i {% else %} ptr.as(UInt64*).value.to_i {% end %}
      break if length < CMSG_HEADER || offset + length > control.size
      level = (ptr + CMSG_LEN_SIZE).as(Int32*).value
      type = (ptr + CMSG_LEN_SIZE + 4).as(Int32*).value
      if level == SOL_SOCKET && type == SCM_RIGHTS
        data = (ptr + CMSG_HEADER).as(Int32*)
        ((length - CMSG_HEADER) // 4).times { |i| fds << data[i] }
      end
      offset += (length + CMSG_ALIGN - 1) & ~(CMSG_ALIGN - 1)
    end
    fds
  end
end
