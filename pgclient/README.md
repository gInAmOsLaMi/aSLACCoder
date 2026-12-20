# pgclient

A PostgreSQL client for Pony: a `PqConnection` actor that connects, runs queries,
and delivers results, built on the system's libpq.

## Status

Beta.

## Installation

Consumed with `PONYPATH` or `ponyc -p`, not corral.

* Point `PONYPATH` at the repository's `packages/` directory, or pass `-p packages`.
* `use pgclient = "pgclient"` to include this package.
* `ponyc -p packages your-app.pony` to compile.

## Dependencies

PostgreSQL development headers (`libpq-dev` / `postgresql-devel`) and a running
PostgreSQL server. The package links against `lib:pq`.

## Usage

```pony
use pgclient = "pgclient"

actor Main
  new create(env: Env) =>
    let conn = pgclient.PqConnection
    conn.connect("postgresql://user@localhost/mydb", _OnConnect)

actor _OnConnect is pgclient.ConnectCallback
  be on_connect(success: Bool, message: String) =>
    if success then
      // run queries with conn.query(sql, notify)
    end
```

A `QueryResult` carries the status, column names, and rows; `is_success()` tells
you whether the query succeeded, and `cell_string(row, col)` reads a cell (or
`None` for NULL). The `dbquery` package wraps this in a friendlier interface.