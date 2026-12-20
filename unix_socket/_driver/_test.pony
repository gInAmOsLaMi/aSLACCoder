use "pony_test"

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    test(_TestSocketType)
    test(_TestSocketCreateAndClose)
    test(_TestEchoRoundTrip)

class \nodoc\ iso _TestSocketType is UnitTest
  fun name(): String => "unix_socket/socket_type"

  fun apply(h: TestHelper) =>
    h.assert_eq[I32](1, SocketType.stream(), "STREAM should be 1")
    h.assert_eq[I32](2, SocketType.dgram(), "DGRAM should be 2")
    h.assert_eq[I32](5, SocketType.seqpacket(), "SEQPACKET should be 5")
    h.complete(true)

actor \nodoc\ _CloseCb is BoolCallback
  let _h: TestHelper
  new create(h: TestHelper) => _h = h
  be apply(success: Bool) =>
    _h.assert_true(success, "close succeeded")
    _h.complete(true)

class \nodoc\ iso _TestSocketCreateAndClose is UnitTest
  fun name(): String => "unix_socket/socket_create_close"

  fun apply(h: TestHelper) =>
    h.long_test(5_000_000_000)
    // Create a stream socket and close it. is_valid is a box method and cannot
    // be called on a tag receiver, so we verify through the close callback.
    let sock = UnixSocket(SocketType.stream())
    sock.close(_CloseCb(h))

// Pathname for the test socket, unique enough to avoid collisions.
primitive \nodoc\ _TestPath
  fun get(): String =>
    "/tmp/opencode/unix_socket_test.sock"

// Server side: bind, listen, accept one client, then echo whatever it sends.
// Notifies the coordinator once it is listening so the client can connect.
actor \nodoc\ _EchoServer is AcceptCallback
  let _h: TestHelper
  let _coordinator: _EchoCoordinator
  let _listener: UnixSocket tag
  var _client: (UnixSocket tag | None) = None

  new create(h: TestHelper, coord: _EchoCoordinator) =>
    _h = h
    _coordinator = coord
    _listener = UnixSocket(SocketType.stream())

  be start() =>
    _listener.bind_path(_TestPath.get(), _BindCb(this))

  // Called by the bind callback once bind succeeds.
  be begin_listen() =>
    _listener.listen(4, this)
    // Listening: tell the coordinator to start the client now.
    _coordinator.server_ready()

  be apply(client: UnixSocket tag) =>
    // Accepted a connection. Stash it and start an echo recv.
    _client = client
    _echo_once()

  fun ref _echo_once() =>
    match _client
    | let c: UnixSocket tag => c.recv_data(64, _EchoRecvCb(_h, c))
    | None => None
    end

  be stop() =>
    _listener.close(_NoopBool(_h))

actor \nodoc\ _BindCb is BoolCallback
  let _server: _EchoServer
  new create(s: _EchoServer) => _server = s
  be apply(success: Bool) =>
    if success then
      _server.begin_listen()
    end

// Coordinates the test: starts the server, then the client once the server is
// listening, so the client never connects to a socket that is not yet bound.
actor \nodoc\ _EchoCoordinator
  let _h: TestHelper
  new create(h: TestHelper) => _h = h

  be run() =>
    let server = _EchoServer(_h, this)
    server.start()

  be server_ready() =>
    let client = _EchoClient(_h)
    client.start()

// Receives one message from the client and echoes it back.
actor \nodoc\ _EchoRecvCb is RecvCallback
  let _h: TestHelper
  let _client: UnixSocket tag
  new create(h: TestHelper, c: UnixSocket tag) =>
    _h = h
    _client = c
  be apply(data: Array[U8] iso, result: I64) =>
    if result > 0 then
      // Echo it back to the client.
      _client.send_data(consume data, _EchoSendCb(_h, _client))
    else
      _h.assert_true(false, "server recv failed: " + result.string())
      _h.complete(false)
    end

actor \nodoc\ _EchoSendCb is I64Callback
  let _h: TestHelper
  let _client: UnixSocket tag
  new create(h: TestHelper, c: UnixSocket tag) =>
    _h = h
    _client = c
  be apply(value: I64) =>
    // Echo sent. Now read the echoed bytes back on the client side, handled by
    // the client's recv callback. Nothing more to do here.
    None

// Client side: connect, send "ping", then recv the echo and verify.
actor \nodoc\ _EchoClient is BoolCallback
  let _h: TestHelper
  let _sock: UnixSocket tag
  new create(h: TestHelper) =>
    _h = h
    _sock = UnixSocket(SocketType.stream())

  be start() =>
    _sock.connect_to_path(_TestPath.get(), this)

  be apply(success: Bool) =>
    if not success then
      _h.assert_true(false, "client connect failed")
      _h.complete(false)
      return
    end
    // Send "ping" (4 bytes) to the server, which echoes it back.
    let msg = recover iso Array[U8] end
    msg.append("ping")
    _sock.send_data(consume msg, _SendDoneCb(_h, _sock))

actor \nodoc\ _SendDoneCb is I64Callback
  let _h: TestHelper
  let _sock: UnixSocket tag
  new create(h: TestHelper, s: UnixSocket tag) =>
    _h = h
    _sock = s
  be apply(value: I64) =>
    if value == 4 then
      _sock.recv_data(64, _ClientRecvCb(_h))
    else
      _h.assert_true(false, "client send failed: " + value.string())
      _h.complete(false)
    end

actor \nodoc\ _ClientRecvCb is RecvCallback
  let _h: TestHelper
  new create(h: TestHelper) => _h = h
  be apply(data: Array[U8] iso, result: I64) =>
    if result == 4 then
      // Verify the echoed bytes are "ping" by comparing as a string.
      let got = String.from_array(consume data)
      let passed = (got == "ping")
      _h.assert_true(passed, "echoed bytes match 'ping', got: " + got)
      _h.complete(passed)
    else
      _h.assert_true(false, "client recv failed: " + result.string())
      _h.complete(false)
    end

actor \nodoc\ _NoopBool is BoolCallback
  let _h: TestHelper
  new create(h: TestHelper) => _h = h
  be apply(success: Bool) => None

class \nodoc\ iso _TestEchoRoundTrip is UnitTest
  fun name(): String => "unix_socket/echo_round_trip"

  fun apply(h: TestHelper) =>
    h.long_test(10_000_000_000)
    // The coordinator starts the server, then the client once the server is
    // listening, so the client never connects before the socket is bound.
    let coord = _EchoCoordinator(h)
    coord.run()