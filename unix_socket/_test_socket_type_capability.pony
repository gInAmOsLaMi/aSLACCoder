use "pony_test"

// Capability demo: the AF_UNIX socket type constants. Stream, datagram, and
// sequential-packet roles map to the C SOCK_* values.
class \nodoc\ iso _TestSocketTypeCapability is UnitTest
  fun name(): String => "unix_socket/socket_type_capability"

  fun apply(h: TestHelper) =>
    // The three socket roles and their C constant values.
    h.assert_eq[I32](1, SocketType.stream(), "STREAM is SOCK_STREAM (1)")
    h.assert_eq[I32](2, SocketType.dgram(), "DGRAM is SOCK_DGRAM (2)")
    h.assert_eq[I32](5, SocketType.seqpacket(), "SEQPACKET is 5")

    h.complete(true)