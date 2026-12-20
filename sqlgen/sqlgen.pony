"""
Public API for sqlgen: a pure-Pony converter that turns CSV or JSON rows into
PostgreSQL SQL — bulk INSERT statements. It is a build-time tool, not a runtime
library: the conversion is pure (parsed rows in, SQL text out), so the parsing
and emission are each testable on their own. Linux only, for the factory's
runtime rules. No Corral; consumers use PONYPATH or ponyc -p.

The CLI (main.pony) reads an input file, picks the CSV or JSON adapter, and
writes the generated SQL to stdout. The conversion logic lives in _SqlInput
(parsing) and _SqlGen (emission) and is exercised directly by the tests.
"""

use "json"

// The result of a conversion: the generated SQL, or an error describing why the
// input could not be converted. Errors are values, not raises, so the CLI can
// report them and the tests can assert on them. The SQL is a val String so the
// caller can print or share it; the builders accumulate as ref and the lift to
// val happens once, here, rather than per field.
type SqlGenResult is (String val | SqlGenError)

// Why a conversion failed, as a value the caller can inspect. A parse failure
// carries the parser's message; a column mismatch names the row and the expected
// and actual field counts. The message is rendered for reporting.
class val SqlGenError
  let message: String

  new val create(message': String) =>
    message = message'

  // The input could not be parsed as CSV or JSON.
  new val parse(message': String) =>
    message = "parse error: " + message'

  // A row's field count did not match the table's column count.
  new val columns(row: USize, expected: USize, got: USize) =>
    message =
      "column mismatch at row " + row.string() +
      ": expected " + expected.string() + " fields, got " + got.string()

  fun string(): String val =>
    message

// The converter entry points. A primitive so the functions are callable without
// an instance and the conversion stays stateless.
primitive SqlGen
  // Convert CSV text to INSERT statements for the given table and columns. When
  // has_header is true the first CSV line names the columns and is dropped. Rows
  // whose field count differs from columns.size() are reported as a column
  // mismatch error rather than silently dropped. batch_size caps the rows per
  // INSERT statement; 0 means one batch for all rows.
  fun csv(
    text: String box,
    table: String box,
    columns: Array[String] box,
    has_header: Bool,
    batch_size: USize
  ): SqlGenResult =>
    match \exhaustive\ _SqlInput.csv(text, has_header)
    | let rows: Array[Array[String ref] box] box =>
      rows_to_sql(table, columns, rows, batch_size)
    | let err: String =>
      SqlGenError.parse(err)
    end

  // Convert JSON text to INSERT statements for the given table and columns. The
  // JSON must be a top-level array whose elements are objects (fields taken in key
  // order) or arrays (fields taken positionally). Rows whose field count differs
  // from columns.size() are reported as a column mismatch error. batch_size caps
  // the rows per INSERT statement; 0 means one batch for all rows.
  fun json(
    text: String box,
    table: String box,
    columns: Array[String] box,
    batch_size: USize
  ): SqlGenResult =>
    match \exhaustive\ _SqlInput.json(text, columns)
    | let rows: Array[Array[String ref] box] box =>
      rows_to_sql(table, columns, rows, batch_size)
    | let err: String =>
      SqlGenError.parse(err)
    end

  // Validate that every row has exactly columns.size() fields, then emit the
  // INSERT batches. A mismatch names the row number and the expected/got counts so
  // the caller can fix the input.
  fun rows_to_sql(
    table: String box,
    columns: Array[String] box,
    rows: Array[Array[String ref] box] box,
    batch_size: USize
  ): SqlGenResult =>
    var i = USize(0)
    while i < rows.size() do
      let row =
        try rows(i)?
        else recover Array[String ref] end
      end
      if row.size() != columns.size() then
        return SqlGenError.columns(i, columns.size(), row.size())
      end
      i = i + 1
    end
    // The builder accumulates as ref; lift the whole statement to val once so
    // the caller can print or share it, instead of cloning per field.
    let sql = _SqlGen.insert_batches(table, columns, rows, batch_size)
    recover val sql.clone() end