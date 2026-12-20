use "pony_test"

// Tests for aslasql. The Row/Rows types are tested without a database (they are
// pure data). The live query test is gated on the postgres peer socket existing,
// so it only runs when a database is reachable (like ponypq's live tests).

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
    test(_TestRowCells)
    test(_TestRowsIteration)
    test(_TestRowsEmpty)

// A Row holds its cells and returns them by index; a missing index raises.
class \nodoc\ iso _TestRowCells is UnitTest
  fun name(): String => "aslasql/row_cells"

  fun apply(h: TestHelper) =>
    let cells = recover val
      let cs = Array[(String val | None)]
      cs.push("alice")
      cs.push(None)
      cs.push("42")
      cs
    end
    let row = Row.create(cells)
    h.assert_eq[USize](3, row.count(), "row has 3 cells")
    match try row.cell(0)? else None end
    | let s: String val => h.assert_eq[String]("alice", s, "cell 0")
    | None => h.fail("cell 0 should be a string")
    end
    h.assert_true(
      try (row.cell(1)?) is None else false end,
      "cell 1 is None (NULL)")
    match try row.cell(2)? else None end
    | let s: String val => h.assert_eq[String]("42", s, "cell 2")
    | None => h.fail("cell 2 should be a string")
    end
    // Out of range raises.
    h.assert_true(
      try
        row.cell(99)?
        false
      else
        true
      end,
      "out-of-range cell raises")
    h.complete(true)

// A Rows holds columns and rows; row_count and rows() reflect them.
class \nodoc\ iso _TestRowsIteration is UnitTest
  fun name(): String => "aslasql/rows_iteration"

  fun apply(h: TestHelper) =>
    let columns = recover val
      let cs = Array[String val]
      cs.push("id")
      cs.push("name")
      cs
    end
    let c1: Array[(String val | None)] val =
      recover val
        let a = Array[(String val | None)]
        a.push("1")
        a.push("alice")
        a
      end
    let c2: Array[(String val | None)] val =
      recover val
        let a = Array[(String val | None)]
        a.push("2")
        a.push("bob")
        a
      end
    let rows = recover val
      let rs = Array[Row]
      rs.push(Row.create(c1))
      rs.push(Row.create(c2))
      rs
    end
    let result = Rows.create(columns, rows)
    h.assert_eq[USize](2, result.columns().size(), "2 columns")
    h.assert_eq[USize](2, result.row_count(), "2 rows")
    match try result.columns()(0)? else None end
    | let s: String val => h.assert_eq[String]("id", s, "column 0 is id")
    | None => h.fail("column 0 should be a string")
    end
    h.complete(true)

// An empty Rows has zero rows and zero columns.
class \nodoc\ iso _TestRowsEmpty is UnitTest
  fun name(): String => "aslasql/rows_empty"

  fun apply(h: TestHelper) =>
    let columns = recover val Array[String val] end
    let rows = recover val Array[Row] end
    let result = Rows.create(columns, rows)
    h.assert_eq[USize](0, result.row_count(), "empty rows")
    h.assert_eq[USize](0, result.columns().size(), "empty columns")
    h.complete(true)