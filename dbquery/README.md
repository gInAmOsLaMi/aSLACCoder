# dbquery

A friendly PostgreSQL query layer for the Pony web framework, built on the
`pgclient` package. A `Database` actor owns a connection, runs queries, and
delivers rows as a structured `Rows` result through a callback.

## Status

Beta.

## Installation

Consumed with `PONYPATH` or `ponyc -p`, not corral.

* Point `PONYPATH` at the repository's `packages/` directory, or pass `-p packages`.
* `use dbquery = "dbquery"` to include this package.
* `ponyc -p packages your-app.pony` to compile.

## Dependencies

PostgreSQL development headers (`libpq-dev` / `postgresql-devel`) and a running
PostgreSQL server. The `pgclient` package links against libpq.

## Usage

```pony
use dbquery = "dbquery"

actor Main
  new create(env: Env) =>
    let db = dbquery.Database(env.out)
    db.connect("postgresql://user@localhost/mydb", _OnConnect(db))

// After connected:
//   db.query("SELECT id, name FROM users", _OnRows)

actor _OnRows is dbquery.RowsNotify
  be on_rows(rows: dbquery.Rows val) =>
    for row in rows.rows().values() do
      // row.cell(0), row.cell(1), ... (String val | None, raises if out of range)
    end
  be on_query_error(message: String) => None
```

`pgclient` runs a SQL string; bind parameters are not exposed by the driver. For
user-supplied values, escape them at the call site or use a vetted allowlist until
bind parameters are available. This is stated in the package docstring, not
hidden.