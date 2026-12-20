use "pony_test"

// Capability demo: the AF_UNIX socket lifecycle for each role. Creates a
// stream, datagram, and sequential-packet socket and closes each. Verifies that
// all three socket types can be created and torn down without crashing. The
// stream echo round trip is covered separately in the driver test suite.
class \nodoc\ iso _TestSocketLifecycleCapability is UnitTest
  fun name(): String => "unix_socket/socket_lifecycle_capability"

  fun apply(h: TestHelper) =>
    h.long_test(5_000_000_000)

    // Create and close one socket of each role. Each close runs through a
    // callback; we complete once all three have reported.
    let tracker = _CloseTracker(h, 3)
    UnixSocket(SocketType.stream()).close(_TrackCb(tracker))
    UnixSocket(SocketType.dgram()).close(_TrackCb(tracker))
    UnixSocket(SocketType.seqpacket()).close(_TrackCb(tracker))

actor \nodoc\ _CloseTracker
  let _h: TestHelper
  var _remaining: USize

  new create(h: TestHelper, n: USize) =>
    _h = h
    _remaining = n

  be done(success: Bool) =>
    if not success then
      _h.assert_true(false, "socket close failed")
    end
    _remaining = _remaining - 1
    if _remaining == 0 then
      _h.complete(true)
    end

actor \nodoc\ _TrackCb is BoolCallback
  let _tracker: _CloseTracker

  new create(t: _CloseTracker) => _tracker = t

  be apply(success: Bool) =>
    _tracker.done(success)