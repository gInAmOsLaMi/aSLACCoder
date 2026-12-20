use ".."
use "pony_bench"
use "collections"

// Microbenchmarks for unix_socket's byte-copy hot path: ByteCopy.prefix copies
// the first n bytes of a buffer into a fresh array. This is the operation the
// socket receive path uses to move bytes out of the kernel buffer, and the
// operation a framing consumer uses to slice a length-prefixed payload, so it
// runs per receive. The socket I/O itself (the recv syscall and ASIO readiness)
// is not a microbenchmark target; this measures only the in-memory copy. Build
// WITHOUT --debug and run with --ponynoyield.
actor Main is BenchmarkList
  new create(env: Env) =>
    PonyBench(env, this)

  fun tag benchmarks(bench: PonyBench) =>
    bench(_Copy64)
    bench(_Copy1024)
    bench(_Copy64Ki)
    bench(_CopyOverRequest)

// Copy 64 bytes (a small control message).
class iso _Copy64 is MicroBenchmark
  let _src: Array[U8] val = _BenchSock.buf(64)

  fun name(): String => "unix_socket/copy_64B"

  fun ref apply() =>
    DoNotOptimise[USize](ByteCopy.prefix(_src, 64).size())
    DoNotOptimise.observe()

// Copy 1 KiB (a typical small frame).
class iso _Copy1024 is MicroBenchmark
  let _src: Array[U8] val = _BenchSock.buf(1024)

  fun name(): String => "unix_socket/copy_1KiB"

  fun ref apply() =>
    DoNotOptimise[USize](ByteCopy.prefix(_src, 1024).size())
    DoNotOptimise.observe()

// Copy 64 KiB (a large frame).
class iso _Copy64Ki is MicroBenchmark
  let _src: Array[U8] val = _BenchSock.buf(65536)

  fun name(): String => "unix_socket/copy_64KiB"

  fun ref apply() =>
    DoNotOptimise[USize](ByteCopy.prefix(_src, 65536).size())
    DoNotOptimise.observe()

// Request more bytes than the buffer holds (the clamp path).
class iso _CopyOverRequest is MicroBenchmark
  let _src: Array[U8] val = _BenchSock.buf(64)

  fun name(): String => "unix_socket/copy_over_request"

  fun ref apply() =>
    DoNotOptimise[USize](ByteCopy.prefix(_src, 1000).size())
    DoNotOptimise.observe()

primitive _BenchSock
  fun buf(n: USize): Array[U8] val =>
    recover val Array[U8].init('x', n) end