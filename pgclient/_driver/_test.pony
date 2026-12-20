use "pony_test"

// True if the postgres peer socket exists, so the live test only runs when a
// database is reachable. Uses libc access(2).
use @access[I32](path: Pointer[U8] tag, mode: I32)

primitive \nodoc\ _SocketCheck
  fun present(): Bool =>
    // F_OK (0) checks existence without requiring access permissions.
    @access("/var/run/postgresql/.s.PGSQL.5432".cstring(), 0) == 0

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    test(_TestConnStatus)
    test(_TestPollStatus)
    test(_TestResultStatus)
    test(_TestQueryResultEmpty)
    test(_TestConnectionClosedState)
    if _SocketCheck.present() then
      test(_TestLiveConnectAndQuery)
    end

class \nodoc\ iso _TestConnStatus is UnitTest
  fun name(): String => "ponypq/conn_status"

  fun apply(h: TestHelper) =>
    h.assert_eq[I32](0, ConnStatus.ok(), "OK should be 0")
    h.assert_eq[I32](1, ConnStatus.bad(), "BAD should be 1")
    h.assert_eq[I32](2, ConnStatus.started(), "STARTED should be 2")
    h.assert_eq[String]("OK", ConnStatus.name(ConnStatus.ok()), "OK name")
    h.assert_eq[String]("BAD", ConnStatus.name(ConnStatus.bad()), "BAD name")
    h.assert_eq[String]("UNKNOWN", ConnStatus.name(999), "unknown name")
    h.complete(true)

class \nodoc\ iso _TestPollStatus is UnitTest
  fun name(): String => "ponypq/poll_status"

  fun apply(h: TestHelper) =>
    h.assert_eq[I32](0, PollStatus.failed(), "FAILED should be 0")
    h.assert_eq[I32](1, PollStatus.reading(), "READING should be 1")
    h.assert_eq[I32](2, PollStatus.writing(), "WRITING should be 2")
    h.assert_eq[I32](3, PollStatus.ok(), "OK should be 3")
    h.complete(true)

class \nodoc\ iso _TestResultStatus is UnitTest
  fun name(): String => "ponypq/result_status"

  fun apply(h: TestHelper) =>
    h.assert_eq[I32](0, ResultStatus.empty_query(), "EMPTY_QUERY should be 0")
    h.assert_eq[I32](1, ResultStatus.command_ok(), "COMMAND_OK should be 1")
    h.assert_eq[I32](2, ResultStatus.tuples_ok(), "TUPLES_OK should be 2")
    h.assert_eq[I32](7, ResultStatus.fatal_error(), "FATAL_ERROR should be 7")
    h.assert_true(
      ResultStatus.is_success(ResultStatus.command_ok()),
      "command_ok is success")
    h.assert_true(
      ResultStatus.is_success(ResultStatus.tuples_ok()),
      "tuples_ok is success")
    h.assert_false(
      ResultStatus.is_success(ResultStatus.fatal_error()),
      "fatal_error is not success")
    h.complete(true)

class \nodoc\ iso _TestQueryResultEmpty is UnitTest
  fun name(): String => "ponypq/query_result_empty"

  fun apply(h: TestHelper) =>
    let result = QueryResult(
      ResultStatus.command_ok(),
      recover ref Array[String] end,
      recover ref Array[ResultRow] end,
      ""
    )
    h.assert_true(result.is_success(), "command_ok result is success")
    h.assert_eq[USize](0, result.columns.size(), "no columns")
    h.assert_eq[USize](0, result.rows.size(), "no rows")
    h.assert_eq[String]("", result.error_msg, "no error")
    h.complete(true)

actor \nodoc\ _NullConnectCallback is ConnectCallback
  let _h: TestHelper
  new create(h: TestHelper) => _h = h
  be on_connect(success: Bool, message: String) =>
    // A malformed conninfo must fail gracefully via the callback without
    // crashing the process.
    _h.assert_false(success, "invalid conninfo fails: " + message)
    _h.complete(true)

class \nodoc\ iso _TestConnectionClosedState is UnitTest
  fun name(): String => "ponypq/connection_closed_state"

  fun apply(h: TestHelper) =>
    h.long_test(5_000_000_000)
    let conn = PqConnection
    // An invalid conninfo (empty host that resolves nowhere) must fail
    // gracefully via the callback. is_opened/status are box methods and cannot
    // be called on a tag receiver from the test.
    let cb = _NullConnectCallback(h)
    // An invalid keyword makes PQconnectStart fail immediately (CONNECTION_BAD),
    // so the callback fires with success=false without any network I/O.
    conn.connect("not_a_real_keyword=1", cb)

// Live integration test. A runner actor owns the connection and chains
// connect then SELECT 1, checking the returned value over the peer socket.
actor \nodoc\ _LiveRunner is ConnectCallback
  let _h: TestHelper
  let _conn: PqConnection
  new create(h: TestHelper) =>
    _h = h
    _conn = PqConnection

  be start() =>
    _conn.connect(
      "host=/var/run/postgresql user=aslacradio dbname=aslacradiodb",
      this
    )

  be on_connect(success: Bool, message: String) =>
    if not success then
      _h.assert_true(false, "live connect failed: " + message)
      _h.complete(false)
      return
    end
    _h.assert_true(true, "live connect to aslacradio-db succeeded")
    _conn.query("SELECT 1 AS n", _LiveQueryCb(_h))

actor \nodoc\ _LiveQueryCb is QueryCallback
  let _h: TestHelper
  new create(h: TestHelper) => _h = h
  be on_query(result: QueryResult iso) =>
    // consume lifts the non-ephemeral iso parameter to ephemeral iso^, which
    // reads as box so the box-view accessors are callable. Done first, before
    // any other use of result.
    let r = consume result
    if not r.is_success() then
      _h.assert_true(false, "query failed: " + r.error_msg)
      _h.complete(false)
      return
    end
    _h.assert_eq[USize](1, r.column_count(), "one column")
    _h.assert_eq[USize](1, r.row_count(), "one row")
    _h.assert_eq[String]("n", r.column_name(0), "column named n")
    var ok = true
    match \exhaustive\ r.cell_string(0, 0)
    | let v: String =>
      if v != "1" then
        _h.assert_eq[String]("1", v, "SELECT 1 returns '1'")
        ok = false
      end
    | None =>
      _h.assert_true(false, "expected a value, got NULL")
      ok = false
    end
    _h.complete(ok)

class \nodoc\ iso _TestLiveConnectAndQuery is UnitTest
  fun name(): String => "ponypq/live_connect_and_query"

  fun apply(h: TestHelper) =>
    h.long_test(15_000_000_000)
    _LiveRunner(h).start()