use "pony_test"

// Registers the sqlgen test suite. The tool's Main (main.pony) is also the test
// harness — a package may define only one Main — so the suite lives here and the
// Main's tests() calls register().
primitive \nodoc\ _SqlGenTests
  fun tag register(test: PonyTest) =>
    test(_TestQuoteEscapesSingleQuote)
    test(_TestQuoteIdDoublesDoubleQuote)
    test(_TestCsvSimpleRows)
    test(_TestCsvHeaderDropped)
    test(_TestCsvQuotedFieldWithComma)
    test(_TestCsvDoubledQuote)
    test(_TestCsvColumnMismatch)
    test(_TestJsonObjectsMappedByColumn)
    test(_TestJsonArraysPositional)
    test(_TestJsonMissingKeyBecomesEmpty)
    test(_TestJsonNotAnArray)
    test(_TestBatchSplitsRows)
    test(_TestEmptyInputYieldsEmpty)

// The builders return a ref String and rows are read through a box view;
// assert_eq wants a val. Lift once for the comparison rather than changing the
// builders' capability. Accepts any String view (ref, box, or val).
primitive \nodoc\ _Lift
  fun apply(s: String box): String val =>
    recover val s.clone() end

// Fetch field i of a row as a val, or "" when the row is too short. Keeps the
// test assertions free of nested try/recover that the parser trips over.
primitive \nodoc\ _Field
  fun apply(row: Array[String ref] box, i: USize): String val =>
    if i < row.size() then
      _Lift(try row(i)? else recover String end end)
    else
      ""
    end

// Count non-overlapping occurrences of needle in haystack by walking find.
// String.split cuts per character, so it cannot count a multi-character
// substring. find raises when the needle is absent, which ends the walk.
primitive \nodoc\ _CountOccurrences
  fun apply(haystack: String box, needle: String box): USize =>
    var count = USize(0)
    var search_from = USize(0)
    var found = true
    while found do
      try
        let pos = haystack.find(needle, search_from.isize())?
        count = count + 1
        search_from = pos.usize() + needle.size()
      else
        found = false
      end
    end
    count

class \nodoc\ iso _TestQuoteEscapesSingleQuote is UnitTest
  fun name(): String => "sqlgen/quote_escapes_single_quote"

  fun apply(h: TestHelper) =>
    h.assert_eq[String]("'it''s'", _Lift(_SqlGen.quote("it's")), "single quote doubled")
    h.assert_eq[String]("''", _Lift(_SqlGen.quote("")), "empty becomes two quotes")
    h.assert_eq[String]("'plain'", _Lift(_SqlGen.quote("plain")), "no quote unchanged")
    h.complete(true)

class \nodoc\ iso _TestQuoteIdDoublesDoubleQuote is UnitTest
  fun name(): String => "sqlgen/quote_id_doubles_double_quote"

  fun apply(h: TestHelper) =>
    h.assert_eq[String]("\"col\"", _Lift(_SqlGen.quote_id("col")), "plain identifier")
    h.assert_eq[String]("\"a\"\"b\"", _Lift(_SqlGen.quote_id("a\"b")), "double quote doubled")
    h.complete(true)

class \nodoc\ iso _TestCsvSimpleRows is UnitTest
  fun name(): String => "sqlgen/csv_simple_rows"

  fun apply(h: TestHelper) =>
    match \exhaustive\ _SqlInput.csv("a,b\nc,d\n", false)
    | let rows: Array[Array[String ref] box] box =>
      h.assert_eq[USize](2, rows.size(), "two rows")
      h.assert_eq[USize](2, (try rows(0)? else recover Array[String ref] end end).size(), "two fields")
    | let err: String =>
      h.fail("csv parse error: " + err)
    end
    h.complete(true)

class \nodoc\ iso _TestCsvHeaderDropped is UnitTest
  fun name(): String => "sqlgen/csv_header_dropped"

  fun apply(h: TestHelper) =>
    match \exhaustive\ _SqlInput.csv("h1,h2\na,b\n", true)
    | let rows: Array[Array[String ref] box] box =>
      h.assert_eq[USize](1, rows.size(), "header dropped, one row left")
      let row = try rows(0)? else recover Array[String ref] end end
      h.assert_eq[String]("a", _Field(row, 0), "first field is a")
      h.assert_eq[String]("b", _Field(row, 1), "second field is b")
    | let err: String =>
      h.fail("csv parse error: " + err)
    end
    h.complete(true)

class \nodoc\ iso _TestCsvQuotedFieldWithComma is UnitTest
  fun name(): String => "sqlgen/csv_quoted_field_with_comma"

  fun apply(h: TestHelper) =>
    match \exhaustive\ _SqlInput.csv("\"a,b\",c\n", false)
    | let rows: Array[Array[String ref] box] box =>
      h.assert_eq[USize](1, rows.size(), "one row")
      let row = try rows(0)? else recover Array[String ref] end end
      h.assert_eq[USize](2, row.size(), "comma inside quotes is one field")
      h.assert_eq[String]("a,b", _Field(row, 0), "field keeps the comma")
    | let err: String =>
      h.fail("csv parse error: " + err)
    end
    h.complete(true)

class \nodoc\ iso _TestCsvDoubledQuote is UnitTest
  fun name(): String => "sqlgen/csv_doubled_quote"

  fun apply(h: TestHelper) =>
    match \exhaustive\ _SqlInput.csv("\"a\"\"b\",c\n", false)
    | let rows: Array[Array[String ref] box] box =>
      let row = try rows(0)? else recover Array[String ref] end end
      h.assert_eq[String]("a\"b", _Field(row, 0), "doubled quote is a literal quote")
    | let err: String =>
      h.fail("csv parse error: " + err)
    end
    h.complete(true)

class \nodoc\ iso _TestCsvColumnMismatch is UnitTest
  fun name(): String => "sqlgen/csv_column_mismatch"

  fun apply(h: TestHelper) =>
    // Two columns declared, but the row has three fields.
    let columns = recover val Array[String].>push("c1").>push("c2") end
    match \exhaustive\ SqlGen.csv("a,b,c\n", "t", columns, false, 0)
    | let sql: String val =>
      h.fail("expected a column mismatch error, got SQL")
    | let err: SqlGenError =>
      h.assert_true(err.string().contains("column mismatch"), "error names the mismatch")
    end
    h.complete(true)

class \nodoc\ iso _TestJsonObjectsMappedByColumn is UnitTest
  fun name(): String => "sqlgen/json_objects_mapped_by_column"

  fun apply(h: TestHelper) =>
    let columns =
      recover val Array[String].>push("b").>push("a") end
    // The JSON object lists a then b; the columns ask for b then a, so the row
    // must follow the column order, not the object key order. The top level is
    // an array holding one object.
    match \exhaustive\ SqlGen.json("[{\"a\":\"1\",\"b\":\"2\"}]", "t", columns, 0)
    | let sql: String val =>
      h.assert_true(sql.contains("'2','1'"), "fields follow column order: " + sql)
    | let err: SqlGenError =>
      h.fail("json error: " + err.string())
    end
    h.complete(true)

class \nodoc\ iso _TestJsonArraysPositional is UnitTest
  fun name(): String => "sqlgen/json_arrays_positional"

  fun apply(h: TestHelper) =>
    let columns = recover val Array[String].>push("c1").>push("c2") end
    match \exhaustive\ SqlGen.json("[[\"x\",\"y\"]]", "t", columns, 0)
    | let sql: String val =>
      h.assert_true(sql.contains("'x','y'"), "array row is positional: " + sql)
    | let err: SqlGenError =>
      h.fail("json error: " + err.string())
    end
    h.complete(true)

class \nodoc\ iso _TestJsonMissingKeyBecomesEmpty is UnitTest
  fun name(): String => "sqlgen/json_missing_key_becomes_empty"

  fun apply(h: TestHelper) =>
    let columns = recover val Array[String].>push("a").>push("missing") end
    match \exhaustive\ SqlGen.json("[{\"a\":\"1\"}]", "t", columns, 0)
    | let sql: String val =>
      h.assert_true(sql.contains("'1',''"), "missing key is an empty field: " + sql)
    | let err: SqlGenError =>
      h.fail("json error: " + err.string())
    end
    h.complete(true)

class \nodoc\ iso _TestJsonNotAnArray is UnitTest
  fun name(): String => "sqlgen/json_not_an_array"

  fun apply(h: TestHelper) =>
    let columns = recover val Array[String].>push("a") end
    match \exhaustive\ SqlGen.json("{\"a\":\"1\"}", "t", columns, 0)
    | let sql: String val =>
      h.fail("expected an error for a non-array top level, got SQL")
    | let err: SqlGenError =>
      h.assert_true(err.string().contains("not an array"), "error says not an array")
    end
    h.complete(true)

class \nodoc\ iso _TestBatchSplitsRows is UnitTest
  fun name(): String => "sqlgen/batch_splits_rows"

  fun apply(h: TestHelper) =>
    let columns = recover val Array[String].>push("c1") end
    // Five rows, batch size 2 -> three INSERT statements (2 + 2 + 1).
    match \exhaustive\ SqlGen.csv("a\nb\nc\nd\ne\n", "t", columns, false, 2)
    | let sql: String val =>
      // String.split cuts per character, so count the substring by walking find.
      h.assert_eq[USize](3, _CountOccurrences(sql, "INSERT INTO"), "three batches")
    | let err: SqlGenError =>
      h.fail("csv error: " + err.string())
    end
    h.complete(true)

class \nodoc\ iso _TestEmptyInputYieldsEmpty is UnitTest
  fun name(): String => "sqlgen/empty_input_yields_empty"

  fun apply(h: TestHelper) =>
    let columns = recover val Array[String].>push("c1") end
    match \exhaustive\ SqlGen.csv("", "t", columns, false, 0)
    | let sql: String val =>
      h.assert_eq[String]("", sql, "empty input yields empty SQL")
    | let err: SqlGenError =>
      h.fail("csv error: " + err.string())
    end
    h.complete(true)