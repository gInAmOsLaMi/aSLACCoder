use "pony_test"

// Capability demo: reading a QueryResult a caller receives from on_query.
// Builds a result with columns and rows, then reads it back through the
// box-view accessors.
class \nodoc\ iso _TestResultCapability is UnitTest
  fun name(): String => "ponypq/result_capability"

  fun apply(h: TestHelper) =>
    // An empty successful result.
    let empty =
      recover iso
        QueryResult(
          ResultStatus.command_ok(),
          recover ref Array[String] end,
          recover ref Array[ResultRow] end,
          ""
        )
      end
    h.assert_true(empty.is_success(), "command_ok result is success")
    h.assert_eq[USize](0, empty.column_count(), "no columns")
    h.assert_eq[USize](0, empty.row_count(), "no rows")
    h.assert_eq[String]("", empty.error_msg, "no error")

    // A result with one column and one row holding the value "42". Build the
    // whole thing inside one recover iso block so the arrays are freshly owned.
    let result =
      recover iso
        let columns = Array[String](1)
        columns.push("answer")
        let cells = Array[(String val | None)](1)
        cells.push(recover val "42" end)
        let rows = Array[ResultRow](1)
        rows.push(ResultRow(consume cells))
        QueryResult(ResultStatus.tuples_ok(), columns, rows, "")
      end

    h.assert_eq[USize](1, result.column_count(), "one column")
    h.assert_eq[String]("answer", result.column_name(0), "column named answer")
    h.assert_eq[USize](1, result.row_count(), "one row")
    match \exhaustive\ result.cell_string(0, 0)
    | let v: String => h.assert_eq[String]("42", v, "cell is 42")
    | None => h.assert_true(false, "cell should hold 42")
    end

    h.complete(true)