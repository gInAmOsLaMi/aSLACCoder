"""
# aslasql

A friendly data layer for the aSLAC full-stack Pony web framework, built on
ponypq (the PostgreSQL client). It wraps a PqConnection in an actor that owns
the connection, runs queries, and delivers rows as a structured `Rows` result
through a callback. This is the ORM-ish piece: not a full object-relational
mapper, but a clean query interface over raw SQL so an app does not touch the
driver's callback machinery directly.

```pony
use dbquery = "dbquery"

actor Main
  new create(env: Env) =>
    let db = aslasql.Database(env.out)
    db.connect("postgresql://user@localhost/mydb", _OnConnect(db))

  // After connected, run a query:
  //   db.query("SELECT id, name FROM users", _OnRows)

// A query callback receives the rows.
actor _OnRows is aslasql.RowsNotify
  be on_rows(rows: aslasql.Rows val) =>
    for row in rows.rows().values() do
      // row.cell(0), row.cell(1), ...
    end
  be on_query_error(message: String) => None
```

Linux only. No Corral; consume with PONYPATH or `ponyc -p`.

## Scope note

Queries run as SQL strings; `query_params` binds values through the extended
protocol ($1, $2, ...), so libpq does the quoting and user-supplied values
need no escaping at the call site. A None value binds SQL NULL. The extended
protocol does not allow multiple commands in one parameterized string; send
those as plain `query` strings.
"""

use pgclient = "pgclient"
use "collections"

// One row of a query result: the cells in column order. A cell is a String val
// or None (NULL). Access with cell(idx); a missing column raises.
class val Row
  let _cells: Array[(String val | None)] val

  new val create(cells': Array[(String val | None)] val) =>
    _cells = cells'

  // The number of columns in this row.
  fun box count(): USize =>
    _cells.size()

  // The cell at idx, or None if the column is NULL. Raises if idx is out of
  // range (the caller asked for a column that does not exist).
  fun box cell(idx: USize): (String val | None) ? =>
    _cells(idx)?

// A query result: the column names and the rows. iterate() walks the rows.
class val Rows
  let _columns: Array[String val] val
  let _rows: Array[Row] val

  new val create(columns': Array[String val] val, rows': Array[Row] val) =>
    _columns = columns'
    _rows = rows'

  // The column names, in order.
  fun box columns(): Array[String val] val =>
    _columns

  // The rows, in order.
  fun box rows(): Array[Row] val =>
    _rows

  // The number of rows.
  fun box row_count(): USize =>
    _rows.size()

// Notified of query results. implementors decide what to do (render, stream,
// log). on_rows delivers the result; on_query_error delivers a failure.
interface tag RowsNotify
  be on_rows(rows: Rows val)
  be on_query_error(message: String)

// Notified of the connection state. implementors decide what to do (start
// queries, log, exit).
interface tag ConnectNotify
  be on_connect(success: Bool, message: String)

// The database: an actor that owns a PqConnection, runs queries, and delivers
// rows through a RowsNotify. One Database per connection; run several for a
// pool.
actor Database
  let _out: OutStream
  var _conn: (pgclient.PqConnection tag | None) = None
  var _connected: Bool = false

  new create(out: OutStream) =>
    _out = out

  // Connect to the database. The conninfo is a libpq connection string
  // (e.g. "postgresql://user@localhost/dbname" or a key=value form). The
  // notify receives on_connect once the connection succeeds or fails.
  be connect(conninfo: String, notify: ConnectNotify tag) =>
    let conn = pgclient.PqConnection
    _conn = conn
    conn.connect(conninfo, _ConnectNotify(notify, this))

  // True once the connection is established.
  fun box is_connected(): Bool =>
    _connected

  // Mark the database connected (called by the connect callback).
  be _mark_connected() =>
    _connected = true

  // Run a query. The notify receives on_rows with the result, or
  // on_query_error on failure. Must be called after connect succeeded.
  be query(sql: String, notify: RowsNotify tag) =>
    match _conn
    | let conn: pgclient.PqConnection tag =>
      conn.query(sql, _QueryNotify(notify))
    | None =>
      notify.on_query_error("database not connected")
    end

  // Run a query with bound parameters ($1, $2, ...). Values are sent as
  // text and libpq does the quoting — no escaping at the call site. A
  // None value binds SQL NULL. The extended protocol does not allow
  // multiple commands in one parameterized string.
  be query_params(
    sql: String,
    params: Array[(String val | None)] val,
    notify: RowsNotify tag)
    =>
    match _conn
    | let conn: pgclient.PqConnection tag =>
      conn.query_params(sql, params, _QueryNotify(notify))
    | None =>
      notify.on_query_error("database not connected")
    end

// Bridges ponypq's ConnectCallback to aslasql's ConnectNotify, and marks the
// Database connected on success.
actor _ConnectNotify is pgclient.ConnectCallback
  let _notify: ConnectNotify
  let _db: Database

  new create(notify: ConnectNotify, db: Database) =>
    _notify = notify
    _db = db

  be on_connect(success: Bool, message: String) =>
    if success then
      _db._mark_connected()
    end
    _notify.on_connect(success, message)

// Bridges ponypq's QueryCallback + ErrorCallback to aslasql's RowsNotify,
// converting a QueryResult into Rows.
actor _QueryNotify is pgclient.QueryCallback
  let _notify: RowsNotify

  new create(notify: RowsNotify) =>
    _notify = notify

  be on_query(result: pgclient.QueryResult iso) =>
    let r = consume result
    // A failure (e.g., connection not opened, SQL error) is delivered as
    // on_query_error, not as empty rows — the caller can tell success from
    // failure. is_success() is true for command_ok / tuples_ok / rows_ok.
    if not r.is_success() then
      _notify.on_query_error(r.error_msg)
      return
    end
    let columns = recover val
      let cols = Array[String val]
      var i = USize(0)
      while i < r.column_count() do
        cols.push(r.column_name(i))
        i = i + 1
      end
      cols
    end
    let rows = recover val
      let rs = Array[Row]
      var i = USize(0)
      while i < r.row_count() do
        let cells = recover val
          let cs = Array[(String val | None)]
          var j = USize(0)
          while j < r.column_count() do
            cs.push(r.cell_string(i, j))
            j = j + 1
          end
          cs
        end
        rs.push(Row(cells))
        i = i + 1
      end
      rs
    end
    _notify.on_rows(Rows(columns, rows))

// The error callback for a query: deliver the message as a query error.
actor _QErrorNotify is pgclient.ErrorCallback
  let _notify: RowsNotify

  new create(notify: RowsNotify) =>
    _notify = notify

  be on_error(message: String) =>
    _notify.on_query_error(message)