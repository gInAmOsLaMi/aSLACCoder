"""
Public API for unix_socket: Linux AF_UNIX domain sockets. Stream, datagram and
sequential-packet roles over pathname or abstract addresses. Nonblocking, driven
by Pony ASIO readiness. No TCP, no IP address family, no subprocesses.
"""

use @memcpy[Pointer[None]](dst: Pointer[None] tag, src: Pointer[None] tag, n: USize)

use driver = "_driver"

type SocketType is driver.SocketType
type UnixSocket is driver.UnixSocket
type BoolCallback is driver.BoolCallback
type I64Callback is driver.I64Callback
type RecvCallback is driver.RecvCallback
type AcceptCallback is driver.AcceptCallback

// Public byte-copy utility. prefix(src, n) copies the first n bytes of src into
// a fresh array, which is the operation the socket receive path uses to move
// bytes out of the kernel buffer and the operation a framing consumer uses to
// slice a length-prefixed payload. Exposed so callers (and the benchmark suite)
// can copy bytes without going through a socket.
primitive ByteCopy
  fun prefix(src: Array[U8] box, n: USize): Array[U8] iso^ =>
    let count = if n > src.size() then src.size() else n end
    let data = recover iso Array[U8].init(0, count) end
    if count > 0 then
      @memcpy(data.cpointer(), src.cpointer(), count)
    end
    data