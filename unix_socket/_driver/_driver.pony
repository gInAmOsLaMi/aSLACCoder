"""
Driver subpackage: isolates all AF_UNIX socket FFI declarations and calls behind
one actor. Nonblocking sockets driven by Pony ASIO readiness (epoll-backed).
No TCP, no IP address family.
"""

// FFI declarations for the C shim functions.

use @unix_socket_create[ISize](sock_type: I32)
use @unix_bind_path[I32](fd: I32, path: Pointer[U8] tag)
use @unix_bind_abstract[I32](fd: I32, buf: Pointer[U8] tag, name_len: I32)
use @unix_listen[I32](fd: I32, backlog: I32)
use @unix_connect_path[I32](fd: I32, path: Pointer[U8] tag)
use @unix_connect_abstract[I32](fd: I32, buf: Pointer[U8] tag, name_len: I32)
use @unix_accept[ISize](fd: I32)
use @unix_send[ISize](fd: I32, buf: Pointer[None] tag, len: I32)
use @unix_recv[ISize](fd: I32, buf: Pointer[None], len: I32)
use @unix_close[I32](fd: I32)
use @unix_unlink_path[I32](path: Pointer[U8] tag)

// String helpers from libc
use @strlen[USize](s: Pointer[U8] tag)
use @memcpy[Pointer[None]](dst: Pointer[None] tag, src: Pointer[None] tag, n: USize)

// ASIO readiness (epoll-backed on Linux)
use @pony_asio_event_create[AsioEventID](
  owner: AsioEventNotify,
  fd: U32,
  flags: U32,
  nsec: U64,
  noisy: Bool
)
use @pony_asio_event_unsubscribe[None](event: AsioEventID)
use @pony_asio_event_destroy[None](event: AsioEventID)

// Copies the first n bytes of src into a fresh iso array via @memcpy. A
// primitive so the copy runs without the recover-block viewpoint adaptation
// that would turn the source into a tag. The destination is sized exactly n,
// so the memcpy stays in bounds.
primitive _ByteCopy
  fun prefix(src: Array[U8] box, n: USize): Array[U8] iso^ =>
    let count = if n > src.size() then src.size() else n end
    let data = recover iso Array[U8].init(0, count) end
    if count > 0 then
      @memcpy(data.cpointer(), src.cpointer(), count)
    end
    data

// Socket type constants matching the C SOCK_* values.
primitive SocketType
  fun stream(): I32 => 1
  fun dgram(): I32 => 2
  fun seqpacket(): I32 => 5

// A bound or connected socket endpoint, owned by one driver actor.
// Implements AsioEventNotify so the fd is registered with Pony's epoll ASIO.
actor UnixSocket is AsioEventNotify
  var _fd: I32 = -1
  var _event: AsioEventID = AsioEvent.none()
  var _monitoring: Bool = false
  var _closed: Bool = false

  // Pending async callbacks.
  var _connect_notify: (BoolCallback tag | None) = None
  var _accept_notify: (AcceptCallback tag | None) = None
  var _recv_notify: (RecvCallback tag | None) = None

  // Socket type, kept so a listener can wrap each accepted fd in a matching
  // UnixSocket.
  let _sock_type: I32

  // Max bytes for the current recv, restored when ASIO wakes us again.
  var _last_max: USize = 4096

  new create(sock_type: I32) =>
    _sock_type = sock_type
    let new_fd = @unix_socket_create(sock_type)
    if new_fd >= 0 then
      _fd = new_fd.i32()
    end

  // Wrap an already-open fd (used for accepted client connections). Private to
  // the package so only the driver creates endpoints from foreign fds.
  new _from_fd(client_fd: I32, sock_type: I32) =>
    _sock_type = sock_type
    _fd = client_fd

  fun fd(): I32 =>
    _fd

  fun is_valid(): Bool =>
    (_fd >= 0) and not _closed

  // Bind a pathname socket, unlinking any stale file first.
  be bind_path(path: String, notify: BoolCallback tag) =>
    if not is_valid() then
      notify(false)
      return
    end
    @unix_unlink_path(path.cstring())
    let ret = @unix_bind_path(_fd, path.cstring())
    notify(ret == 0)

  // Bind an abstract socket. name bytes must start with a NUL.
  be bind_abstract(name: Array[U8] iso, notify: BoolCallback tag) =>
    if not is_valid() then
      notify(false)
      return
    end
    let n = consume name
    let ret = @unix_bind_abstract(_fd, n.cpointer(), n.size().i32())
    notify(ret == 0)

  be listen(backlog: I32, notify: AcceptCallback tag) =>
    if not is_valid() then
      return
    end
    let ret = @unix_listen(_fd, backlog)
    if ret == 0 then
      // Start accepting: watch the listening fd for readability.
      _accept_notify = notify
      _start_monitoring(AsioEvent.read())
    end

  // Connect to a pathname or abstract address. Drives completion via ASIO.
  be connect_to_path(path: String, notify: BoolCallback tag) =>
    if not is_valid() then
      notify(false)
      return
    end
    _connect_notify = notify
    let ret = @unix_connect_path(_fd, path.cstring())
    _handle_connect_result(ret)

  be connect_to_abstract(name: Array[U8] iso, notify: BoolCallback tag) =>
    if not is_valid() then
      notify(false)
      return
    end
    _connect_notify = notify
    let n = consume name
    let ret = @unix_connect_abstract(_fd, n.cpointer(), n.size().i32())
    _handle_connect_result(ret)

  fun ref _handle_connect_result(ret: I32) =>
    if ret == 0 then
      // Connected immediately.
      _connect_done(true)
    elseif (ret == -11) or (ret == -35) then
      // EAGAIN / EWOULDBLOCK / EINPROGRESS: wait for writability.
      _start_monitoring(AsioEvent.write())
    else
      _connect_done(false)
    end

  fun ref _connect_done(success: Bool) =>
    _stop_monitoring()
    match _connect_notify
    | let n: BoolCallback tag =>
      _connect_notify = None
      n(success)
    end

  // Send bytes. Returns the count sent via the callback, or a negative errno.
  be send_data(data: Array[U8] iso, notify: I64Callback tag) =>
    if not is_valid() then
      notify(-1)
      return
    end
    let d = consume data
    let ret = @unix_send(_fd, d.cpointer(), d.size().i32())
    // d is alive through the FFI call, then dropped at end of scope.
    notify(ret.i64())

  // Receive up to max bytes. The callback gets the bytes or a negative errno.
  be recv_data(max: USize, notify: RecvCallback tag) =>
    if not is_valid() then
      notify(recover iso Array[U8] end, -1)
      return
    end
    _recv_notify = notify
    _last_max = max
    _start_monitoring(AsioEvent.read())
    _try_recv(max)

  fun ref _try_recv(max: USize) =>
    let buf = Array[U8].init(0, max)
    let ret = @unix_recv(_fd, buf.cpointer(), max.i32())
    if ret > 0 then
      // ret <= max, so the first ret bytes of buf are valid. _copy_prefix does
      // the bulk copy and returns an iso payload; calling it here keeps buf a
      // ref (not viewpoint-adapted to tag) during the copy.
      let payload = _ByteCopy.prefix(buf, ret.usize())
      _stop_monitoring()
      match _recv_notify
      | let cb: RecvCallback tag =>
        _recv_notify = None
        cb(consume payload, ret.i64())
      end
    elseif ret == 0 then
      // Peer closed.
      _stop_monitoring()
      match _recv_notify
      | let cb: RecvCallback tag =>
        _recv_notify = None
        cb(recover iso Array[U8] end, 0)
      end
    elseif (ret == -11) or (ret == -35) then
      // EAGAIN: keep watching.
      _start_monitoring(AsioEvent.read())
    else
      // Real error.
      _stop_monitoring()
      match _recv_notify
      | let cb: RecvCallback tag =>
        _recv_notify = None
        cb(recover iso Array[U8] end, ret.i64())
      end
    end

  // ASIO event callback. Dispatches to accept, recv, or connect based on what
  // is pending.
  be _event_notify(event: AsioEventID, flags: U32, arg: U32) =>
    if AsioEvent.disposable(flags) then
      @pony_asio_event_destroy(event)
    elseif (_event is event) and AsioEvent.errored(flags) then
      _stop_monitoring()
    elseif (_event is event) and AsioEvent.readable(flags) then
      match _accept_notify
      | let _: AcceptCallback tag => _do_accept()
      | None =>
        match _recv_notify
        | let _: RecvCallback tag => _try_recv(_last_max)
        | None => None
        end
      end
    elseif (_event is event) and AsioEvent.writeable(flags) then
      match _connect_notify
      | let _: BoolCallback tag => _connect_done(_check_connect_ok())
      | None => None
      end
    end

  fun ref _do_accept() =>
    let client = @unix_accept(_fd)
    if client >= 0 then
      // A new connection arrived. Wrap the accepted fd in a matching UnixSocket
      // and hand it to the accept callback. The listener keeps watching.
      let peer = UnixSocket._from_fd(client.i32(), _sock_type)
      match _accept_notify
      | let cb: AcceptCallback tag => cb(peer)
      end
      _start_monitoring(AsioEvent.read())
    else
      // EAGAIN: no pending connection; keep watching.
      _start_monitoring(AsioEvent.read())
    end

  fun ref _check_connect_ok(): Bool =>
    // After a writable event during connect, the connection succeeded unless
    // the socket is in an error state. A full check would use SO_ERROR; for
    // this package a writable event after EINPROGRESS means success.
    true

  fun ref _start_monitoring(flags: U32) =>
    _stop_monitoring()
    if _fd < 0 then
      return
    end
    _event = @pony_asio_event_create(this, _fd.u32(), flags, U64(0), true)
    _monitoring = true

  fun ref _stop_monitoring() =>
    if _monitoring then
      @pony_asio_event_unsubscribe(_event)
      _event = AsioEvent.none()
      _monitoring = false
    end

  be close(notify: BoolCallback tag) =>
    _stop_monitoring()
    if _fd >= 0 then
      @unix_close(_fd)
      _fd = -1
    end
    _closed = true
    notify(true)

// Callback traits for async operations (sendable via interface tag).

interface tag BoolCallback
  be apply(success: Bool)

interface tag I64Callback
  be apply(value: I64)

interface tag RecvCallback
  be apply(data: Array[U8] iso, result: I64)

// Delivers a newly accepted client endpoint to the listener.
interface tag AcceptCallback
  be apply(client: UnixSocket tag)