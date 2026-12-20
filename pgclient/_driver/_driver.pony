"""
Driver subpackage: isolates all libpq FFI declarations and calls behind one
actor. Nonblocking connect, query and cancel only. PGconn, PGresult and
PGcancelConn stay opaque behind this boundary.
"""

use "lib:pq"
use "cincludedir:/usr/include/postgresql"

// FFI declarations for the C shim functions.

// Nonblocking connection
use @pq_connect_start[Pointer[None]](conninfo: Pointer[U8] tag)
use @pq_set_silent_notices[None](conn: Pointer[None])
use @pq_connect_poll[I32](conn: Pointer[None])
use @pq_status[I32](conn: Pointer[None])
use @pq_setnonblocking[I32](conn: Pointer[None], arg: I32)
use @pq_socket[I32](conn: Pointer[None])
use @pq_finish[None](conn: Pointer[None])

// Nonblocking query
use @pq_send_query[I32](conn: Pointer[None], query: Pointer[U8] tag)
use @pq_send_query_params[I32](
  conn: Pointer[None],
  command: Pointer[U8] tag,
  n_params: I32,
  param_values: Pointer[Pointer[U8 val] tag] tag,
  param_formats: Pointer[I32] tag,
  result_format: I32
)

// Input consumption and result retrieval
use @pq_consume_input[I32](conn: Pointer[None])
use @pq_is_busy[I32](conn: Pointer[None])
use @pq_get_result[Pointer[None]](conn: Pointer[None])
use @pq_flush[I32](conn: Pointer[None])

// Result accessors
use @pq_result_status[I32](res: Pointer[None])
use @pq_ntuples[I32](res: Pointer[None])
use @pq_nfields[I32](res: Pointer[None])
use @pq_fname[Pointer[U8]](res: Pointer[None], field_num: I32)
use @pq_getvalue_copy[Pointer[U8]](res: Pointer[None], tup_num: I32, field_num: I32)
use @pq_getisnull[I32](res: Pointer[None], tup_num: I32, field_num: I32)
use @pq_getlength[I32](res: Pointer[None], tup_num: I32, field_num: I32)
use @pq_result_error_message[Pointer[U8]](res: Pointer[None])
use @pq_res_status_name[Pointer[U8]](status: I32)
use @pq_clear[None](res: Pointer[None])

// Connection error message
use @pq_error_message_copy[Pointer[U8]](conn: Pointer[None])
use @pq_free[None](ptr: Pointer[None])

// Nonblocking cancel
use @pq_cancel_create[Pointer[None]](conn: Pointer[None])
use @pq_cancel_start[I32](cancel: Pointer[None])
use @pq_cancel_poll[I32](cancel: Pointer[None])
use @pq_cancel_socket[I32](cancel: Pointer[None])
use @pq_cancel_error_message_copy[Pointer[U8]](cancel: Pointer[None])
use @pq_cancel_finish[None](cancel: Pointer[None])

// String helpers from libc
use @strlen[USize](s: Pointer[U8] tag)
use @memcpy[Pointer[None]](dst: Pointer[None] tag, src: Pointer[None] tag, n: USize)
use @strdup[Pointer[U8]](s: Pointer[U8] tag)
use @free[None](p: Pointer[U8] tag)

// ASIO readiness (epoll-backed on Linux)
// pony_asio_event_create is declared by the fork stdlib
// (packages/time/timers.pony) with the app pointer
// removed: (fd, flags, nsec, noisy). Declared here with
// the matching signature so this package can call it.
// pony_asio_event_unsubscribe and pony_asio_event_destroy
// are also stdlib-declared with identical signatures, so
// their duplicate declarations here are removed.
use @pony_asio_event_create[AsioEventID](
  owner: AsioEventNotify,
  fd: U32,
  flags: U32,
  nsec: U64,
  noisy: Bool
)
use @pony_asio_event_unsubscribe[None](event: AsioEventID)
use @pony_asio_event_destroy[None](event: AsioEventID)

// Copies a NUL-terminated C string into a new Pony String. A primitive so it
// is sendable and usable inside recover blocks, unlike an actor method.
primitive CStringUtil
  fun copy(ptr: Pointer[U8]): String =>
    if ptr.is_null() then
      return ""
    end
    let len = @strlen(ptr)
    if len == USize(0) then
      return ""
    end
    let bytes = recover iso Array[U8].init(0, len) end
    @memcpy(bytes.cpointer(), ptr, len)
    String.from_iso_array(consume bytes)

// Connection status constants matching ConnStatusType from libpq-fe.h.
primitive ConnStatus
  fun ok(): I32 => 0
  fun bad(): I32 => 1
  fun started(): I32 => 2
  fun made(): I32 => 3
  fun awaiting_response(): I32 => 4
  fun auth_ok(): I32 => 5

  fun name(status: I32): String =>
    if status == ok() then "OK"
    elseif status == bad() then "BAD"
    elseif status == started() then "STARTED"
    elseif status == made() then "MADE"
    elseif status == awaiting_response() then "AWAITING_RESPONSE"
    elseif status == auth_ok() then "AUTH_OK"
    else "UNKNOWN"
    end

// Polling status constants matching PostgresPollingStatusType.
primitive PollStatus
  fun failed(): I32 => 0
  fun reading(): I32 => 1
  fun writing(): I32 => 2
  fun ok(): I32 => 3
  fun active(): I32 => 4

// Result status constants matching ExecStatusType.
primitive ResultStatus
  fun empty_query(): I32 => 0
  fun command_ok(): I32 => 1
  fun tuples_ok(): I32 => 2
  fun bad_response(): I32 => 5
  fun nonfatal_error(): I32 => 6
  fun fatal_error(): I32 => 7

  fun is_success(status: I32): Bool =>
    (status == command_ok()) or (status == tuples_ok())

// A single result row: column values as Pony-owned Strings, NULL as None.
// Storing String (a class val) instead of raw byte arrays avoids handing a
// capability-varying reference back through a box-view accessor.
class ResultRow
  let values: Array[(String val | None)] ref

  new create(vals: Array[(String val | None)] ref) =>
    values = vals

  fun box value_count(): USize =>
    values.size()

// Result metadata and rows copied out of a PGresult before it is cleared.
class QueryResult
  let status: I32
  let columns: Array[String] ref
  let rows: Array[ResultRow] ref
  let error_msg: String

  new create(
    status': I32,
    columns': Array[String] ref,
    rows': Array[ResultRow] ref,
    error': String
  ) =>
    status = status'
    columns = columns'
    rows = rows'
    error_msg = error'

  fun is_success(): Bool =>
    ResultStatus.is_success(status)

  // Box-view accessors so callers holding an iso QueryResult can inspect the
  // result without consuming its fields. An iso reference viewpoint-adapts
  // these box methods, which read as if called on a shared value.
  fun box column_count(): USize =>
    columns.size()

  fun box row_count(): USize =>
    rows.size()

  fun box column_name(idx: USize): String =>
    if idx < columns.size() then
      try columns(idx)? else "" end
    else
      ""
    end

  // Extract the cell at (row, col) as a String, or None for NULL / out of
  // range. Returns String val (immutable, shareable) so the result is safe to
  // hand back through a box-view accessor.
  fun box cell_string(row_idx: USize, col_idx: USize): (String val | None) =>
    if (row_idx >= rows.size()) then
      return None
    end
    let row = try rows(row_idx)? else return None end
    if (col_idx >= row.value_count()) then
      return None
    end
    try
      match \exhaustive\ row.values(col_idx)?
      | let s: String val => s
      | None => None
      end
    else
      None
    end

// A query held in the queue while another command is in flight.
class PendingQuery
  let sql: String val
  let params: (Array[(String val | None)] val | None)
  let notify: QueryCallback tag

  new create(
    sql': String val,
    params': (Array[(String val | None)] val | None),
    notify': QueryCallback tag)
    =>
    sql = sql'
    params = params'
    notify = notify'

// Callback traits for async operations (sendable via interface tag).

interface tag ConnectCallback
  be on_connect(success: Bool, message: String)

interface tag QueryCallback
  be on_query(result: QueryResult iso)

interface tag ErrorCallback
  be on_error(message: String)

// Connection actor — manages one nonblocking libpq connection.
// Implements AsioEventNotify so the connection fd is registered with the Pony
// epoll-backed ASIO. One actor owns one PGconn.
actor PqConnection is AsioEventNotify
  var _conn: Pointer[None] = Pointer[None]
  var _opened: Bool = false
  var _nonblocking: Bool = false

  // ASIO readiness state.
  var _event: AsioEventID = AsioEvent.none()
  var _monitoring: Bool = false
  var _connect_notify: (ConnectCallback tag | None) = None
  var _query_notify: (QueryCallback tag | None) = None
  var _cancel: Pointer[None] = Pointer[None]
  // Queries that arrived while one was in flight. libpq rejects a second
  // send until the first command's results are consumed, so these wait
  // their turn and start when the in-flight one completes.
  var _pending: Array[PendingQuery] = Array[PendingQuery]

  new create() =>
    None

  fun is_opened(): Bool =>
    _opened

  fun status(): I32 =>
    if not _opened then
      return ConnStatus.bad()
    end
    @pq_status(_conn)

  fun status_name(): String =>
    ConnStatus.name(status())

  // Start a nonblocking connection. Drive it to completion with ASIO readiness.
  be connect(conninfo: String, notify: ConnectCallback tag) =>
    if _opened then
      notify.on_connect(false, "connection already opened")
      return
    end

    _conn = @pq_connect_start(conninfo.cstring())
    if _conn.is_null() then
      notify.on_connect(false, "PQconnectStart returned NULL")
      return
    end

    // Notices (e.g. "relation already exists") go to stderr by default;
    // silence them for the life of the connection.
    @pq_set_silent_notices(_conn)

    // PQconnectStart can return a non-null handle that is already CONNECTION_BAD
    // (for example an invalid conninfo). Fail immediately instead of polling a
    // dead connection forever.
    if @pq_status(_conn) == ConnStatus.bad() then
      let msg = _conn_error()
      @pq_finish(_conn)
      _conn = Pointer[None]
      notify.on_connect(false, msg)
      return
    end

    _connect_notify = notify
    // Register a persistent read+write event for the whole connect phase. The
    // first PQconnectPoll must be preceded by the socket being write-ready so
    // libpq sends its startup packet; a single persistent event avoids the
    // tear-down/recreate race that drops a readable notification mid-handshake.
    _start_connect_readiness()

  // Send a query without waiting. Collect results when the server responds.
  be query(sql: String, notify: QueryCallback tag) =>
    if not _opened then
      let err = recover iso QueryResult(
        ResultStatus.fatal_error(),
        recover ref Array[String] end,
        recover ref Array[ResultRow] end,
        "connection not opened"
      ) end
      notify.on_query(consume err)
      return
    end

    match _query_notify
    | None =>
      _begin_query(sql, None, notify)
    | let queued: QueryCallback tag =>
      // A command is in flight; its results are not consumed yet. Queue
      // this one — it starts when the in-flight command completes.
      let sql_val: String val = sql.clone()
      _pending.push(PendingQuery(sql_val, None, queued))
    end

  // Send a query with bound parameters ($1, $2, ...). Values go over as
  // text; libpq does the quoting, so no SQL-literal escaping is needed at
  // the call site. A None value binds SQL NULL. The extended protocol does
  // not allow multiple commands in one parameterized string.
  be query_params(
    sql: String,
    params: Array[(String val | None)] val,
    notify: QueryCallback tag)
    =>
    if not _opened then
      let err = recover iso QueryResult(
        ResultStatus.fatal_error(),
        recover ref Array[String] end,
        recover ref Array[ResultRow] end,
        "connection not opened"
      ) end
      notify.on_query(consume err)
      return
    end

    match _query_notify
    | None =>
      _begin_query(sql, params, notify)
    | let queued: QueryCallback tag =>
      let sql_val: String val = sql.clone()
      _pending.push(PendingQuery(sql_val, params, queued))
    end

  fun ref _begin_query(
    sql: String,
    params: (Array[(String val | None)] val | None),
    notify: QueryCallback tag)
    =>
    _query_notify = notify
    let sent =
      match params
      | None => @pq_send_query(_conn, sql.cstring())
      | let ps: Array[(String val | None)] val => _send_params(sql, ps)
      end
    if sent == 0 then
      let err = recover iso QueryResult(
        ResultStatus.fatal_error(),
        recover ref Array[String] end,
        recover ref Array[ResultRow] end,
        _conn_error()
      ) end
      _query_notify = None
      notify.on_query(consume err)
      return
    end
    // Flush output, then wait for the server response via readiness.
    @pq_flush(_conn)
    _start_readiness(false)
    // The response may already be buffered when the event is registered;
    // an edge-triggered event does not report a level that was set before
    // registration. Run one pump pass immediately.
    _consume_and_collect()

  fun ref _send_params(
    sql: String,
    params: Array[(String val | None)] val)
    : I32
    =>
    // PQsendQueryParams copies the values during the call, so the C
    // strings only need to live this long: strdup each value (a NULL value
    // binds SQL NULL via a null pointer) and free them all afterwards.
    let values = Array[Pointer[U8] tag](params.size())
    var failed = false
    for v in params.values() do
      match v
      | let s: String val =>
        let p = @strdup(s.cstring())
        if p.is_null() then
          failed = true
        end
        values.push(p)
      | None =>
        values.push(Pointer[U8])
      end
    end
    if failed then
      for p in values.values() do
        @free(p)
      end
      return 0
    end
    // NULL formats means "all text"; result format 1 is text too.
    let sent = @pq_send_query_params(
      _conn,
      sql.cstring(),
      params.size().i32(),
      values.cpointer(),
      Pointer[I32],
      1)
    for p in values.values() do
      @free(p)
    end
    sent

  // Cancel an in-progress query through a nonblocking cancel connection.
  be cancel(notify: ErrorCallback tag) =>
    if not _opened then
      notify.on_error("connection not opened")
      return
    end

    _cancel = @pq_cancel_create(_conn)
    if _cancel.is_null() then
      notify.on_error("PQcancelCreate returned NULL")
      return
    end

    let started = @pq_cancel_start(_cancel)
    if started == 0 then
      let msg = _cancel_error()
      @pq_cancel_finish(_cancel)
      _cancel = Pointer[None]
      notify.on_error(msg)
      return
    end
    // Drive the cancel to completion.
    _poll_cancel(notify)

  be finish(notify: ErrorCallback tag) =>
    _stop_monitoring()
    if not _cancel.is_null() then
      @pq_cancel_finish(_cancel)
      _cancel = Pointer[None]
    end
    if _opened then
      @pq_finish(_conn)
      _conn = Pointer[None]
      _opened = false
      _nonblocking = false
    end
    notify.on_error("")

  // Drive PQconnectPoll until OK or FAILED. Pony ASIO is edge-triggered and
  // one-shot, so each event advances the handshake exactly one step: flush,
  // PQconnectPoll, then consume input if libpq returned READING. The readable
  // event provides the "wait for the server" between polls. Calling
  // PQconsumeInput before PQconnectPoll stalls the state machine, so the order
  // matters.
  be _poll_connect() =>
    // During the connect phase _opened is still false; only the handle matters.
    if _conn.is_null() then
      _deliver_connect(false, "connection lost")
      return
    end

    @pq_flush(_conn)
    let poll = @pq_connect_poll(_conn)
    if poll == PollStatus.reading() then
      @pq_consume_input(_conn)
    end

    if poll == PollStatus.ok() then
      // Connection established. Switch to nonblocking for queries.
      if not _nonblocking then
        _nonblocking = (@pq_setnonblocking(_conn, 1) == 0)
      end
      _opened = true
      _stop_monitoring()
      _deliver_connect(true, "")
    elseif poll == PollStatus.writing() then
      // libpq needs to send; watch for write readiness.
      _start_readiness(true)
    elseif poll == PollStatus.reading() then
      // Still reading; wait for the next readable edge with the data pending.
      _start_readiness(false)
    else
      _stop_monitoring()
      _deliver_connect(false, _conn_error())
    end

  // Drive PQcancelPoll until OK or FAILED.
  be _poll_cancel(notify: ErrorCallback tag) =>
    if _cancel.is_null() then
      notify.on_error("cancel handle lost")
      return
    end

    let poll = @pq_cancel_poll(_cancel)
    if poll == PollStatus.ok() then
      @pq_cancel_finish(_cancel)
      _cancel = Pointer[None]
      notify.on_error("")
    elseif (poll == PollStatus.reading()) or (poll == PollStatus.writing()) then
      // Cancel needs the socket; for simplicity poll again on next message.
      _poll_cancel(notify)
    else
      let msg = _cancel_error()
      @pq_cancel_finish(_cancel)
      _cancel = Pointer[None]
      notify.on_error(msg)
    end

  // Consume available input, then collect any complete results.
  be _consume_and_collect() =>
    if not _opened or _conn.is_null() then
      return
    end

    @pq_consume_input(_conn)
    if @pq_is_busy(_conn) == 1 then
      // The command is incomplete. Watch for the next readable edge, then
      // close the re-arm race: bytes that arrived while the event was
      // being replaced are pulled in by the consume below, and if the
      // command completed meanwhile, it is delivered without waiting for
      // an edge that may never come.
      _start_readiness(false)
      @pq_consume_input(_conn)
      if @pq_is_busy(_conn) == 0 then
        _drain_and_deliver()
      end
      return
    end
    _drain_and_deliver()

  fun ref _drain_and_deliver() =>
    // PQgetResult returns a sequence of results terminated by a null
    // pointer. Drain the whole sequence, keeping the first non-null
    // result, so the connection is left idle and a follow-up query is
    // not rejected with "another command is already in progress".
    var qr: (QueryResult iso | None) = None
    var res = @pq_get_result(_conn)
    while not res.is_null() do
      if qr is None then
        qr = _extract_result(res)
      end
      @pq_clear(res)
      res = @pq_get_result(_conn)
    end

    match \exhaustive\ consume qr
    | let result: QueryResult iso =>
      match \exhaustive\ _query_notify
      | let n: QueryCallback tag =>
        _query_notify = None
        _stop_monitoring()
        n.on_query(consume result)
      | None => None
      end
    | None =>
      // Command complete with no result; keep watching for a follow-up.
      _start_readiness(false)
    end

    // The command that owned this connection is complete. Start the next
    // queued query, if one waited.
    if _pending.size() > 0 then
      try
        let entry = _pending.shift()?
        _begin_query(entry.sql, entry.params, entry.notify)
      end
    end

  // ASIO event callback. Drives the connect or query state machine.
  be _event_notify(event: AsioEventID, flags: U32, arg: U32) =>
    if AsioEvent.disposable(flags) then
      @pony_asio_event_destroy(event)
    elseif (_event is event) and AsioEvent.errored(flags) then
      _stop_monitoring()
      match _connect_notify
      | let n: ConnectCallback tag =>
        _connect_notify = None
        n.on_connect(false, "ASIO event error")
      end
    elseif (_event is event) then
      // Advance the appropriate state machine.
      match \exhaustive\ _connect_notify
      | let _: ConnectCallback tag => _poll_connect()
      | None => _consume_and_collect()
      end
    end

  // Register a persistent read+write event for the connect phase. Watching both
  // directions lets one event drive the whole PQconnectPoll handshake without
  // tearing the event down between polls.
  fun ref _start_connect_readiness() =>
    _stop_monitoring()
    let fd = @pq_socket(_conn)
    if fd < 0 then
      match _connect_notify
      | let n: ConnectCallback tag =>
        _connect_notify = None
        n.on_connect(false, "no socket available")
      end
      return
    end
    let flags = AsioEvent.read_write()
    _event = @pony_asio_event_create(this, fd.u32(), flags, U64(0), true)
    _monitoring = true

  // Register the connection socket with Pony ASIO for readiness.
  fun ref _start_readiness(writable: Bool) =>
    _stop_monitoring()
    let fd = @pq_socket(_conn)
    if fd < 0 then
      match _connect_notify
      | let n: ConnectCallback tag =>
        _connect_notify = None
        n.on_connect(false, "no socket available")
      end
      return
    end
    let flags = if writable then AsioEvent.write() else AsioEvent.read() end
    // noisy=true so the event fires even when the readiness state does not
    // change between polls; matches the runtime's own stdin registration.
    _event = @pony_asio_event_create(this, fd.u32(), flags, U64(0), true)
    _monitoring = true

  fun ref _stop_monitoring() =>
    if _monitoring then
      @pony_asio_event_unsubscribe(_event)
      _event = AsioEvent.none()
      _monitoring = false
    end

  fun ref _deliver_connect(success: Bool, message: String) =>
    match _connect_notify
    | let n: ConnectCallback tag =>
      _connect_notify = None
      n.on_connect(success, message)
    end

  // Copy a PGresult's metadata and rows into Pony-owned values, then the
  // caller clears the PGresult.
  fun _extract_result(res: Pointer[None]): QueryResult iso^ =>
    let rstatus = @pq_result_status(res)
    let err = _result_error(res)
    let success = ResultStatus.is_success(rstatus)
    let ncols = if success then @pq_nfields(res).usize() else 0 end
    let nrows = if success then @pq_ntuples(res).usize() else 0 end

    // Build everything inside one recover iso block. Arrays created inside the
    // block are freshly owned, and CStringUtil.copy is a primitive so it is
    // sendable here. The assembled QueryResult is lifted to iso for the caller
    // to send across the actor boundary.
    recover iso
      let columns = Array[String](ncols)
      let rows = Array[ResultRow](nrows)

      if success then
        var c = USize(0)
        while c < ncols do
          columns.push(CStringUtil.copy(@pq_fname(res, c.i32())))
          c = c + 1
        end

        var r = USize(0)
        while r < nrows do
          let vals = Array[(String val | None)](ncols)
          var col = USize(0)
          while col < ncols do
            if @pq_getisnull(res, r.i32(), col.i32()) == 1 then
              vals.push(None)
            else
              let ptr = @pq_getvalue_copy(res, r.i32(), col.i32())
              if ptr.is_null() then
                vals.push(None)
              else
                let s = CStringUtil.copy(ptr)
                @pq_free(ptr)
                vals.push(consume s)
              end
            end
            col = col + 1
          end
          rows.push(ResultRow(consume vals))
          r = r + 1
        end
      end

      QueryResult(rstatus, columns, rows, err)
    end

  fun _conn_error(): String =>
    let ptr = @pq_error_message_copy(_conn)
    if ptr.is_null() then
      return "unknown libpq error"
    end
    let s = CStringUtil.copy(ptr)
    @pq_free(ptr)
    s

  fun _cancel_error(): String =>
    let ptr = @pq_cancel_error_message_copy(_cancel)
    if ptr.is_null() then
      return "unknown cancel error"
    end
    let s = CStringUtil.copy(ptr)
    @pq_free(ptr)
    s

  fun _result_error(res: Pointer[None]): String =>
    let rstatus = @pq_result_status(res)
    if ResultStatus.is_success(rstatus) then
      return ""
    end
    CStringUtil.copy(@pq_result_error_message(res))