use ".."
use "pony_bench"
use "collections"

// Microbenchmarks for ponypq's pure-CPU result-reading path: the box-view
// accessors (row_count, column_name, cell_string) that a caller uses to pull
// values out of a QueryResult. These run per-cell on every query, so they are a
// genuine hot path. The connection and query themselves are I/O-bound (libpq over
// a socket) and are not microbenchmark targets; this measures only the in-memory
// result inspection. Build WITHOUT --debug and run with --ponynoyield.
actor Main is BenchmarkList
  new create(env: Env) =>
    PonyBench(env, this)

  fun tag benchmarks(bench: PonyBench) =>
    bench(_RowCount)
    bench(_ColumnName)
    bench(_CellString)
    bench(_CellStringNull)

// row_count() on a result with many rows.
class iso _RowCount is MicroBenchmark
  let _result: QueryResult = _BenchPq.make_result(100)

  fun name(): String => "ponypq/row_count_100"

  fun ref apply() =>
    DoNotOptimise[USize](_result.row_count())
    DoNotOptimise.observe()

// column_name() across all columns.
class iso _ColumnName is MicroBenchmark
  let _result: QueryResult = _BenchPq.make_result(1)

  fun name(): String => "ponypq/column_name"

  fun ref apply() =>
    var i = USize(0)
    let n = _result.column_count()
    while i < n do
      DoNotOptimise[String](_result.column_name(i))
      i = i + 1
    end
    DoNotOptimise.observe()

// cell_string() reading every cell of a wide result (the common read path).
class iso _CellString is MicroBenchmark
  let _result: QueryResult = _BenchPq.make_result(50)

  fun name(): String => "ponypq/cell_string_50x3"

  fun ref apply() =>
    var r = USize(0)
    let rows = _result.row_count()
    while r < rows do
      var c = USize(0)
      let cols = _result.column_count()
      while c < cols do
        match _result.cell_string(r, c)
        | let v: String val => DoNotOptimise[USize](v.size())
        | None => DoNotOptimise[USize](0)
        end
        c = c + 1
      end
      r = r + 1
    end
    DoNotOptimise.observe()

// cell_string() on a NULL cell (the None branch).
class iso _CellStringNull is MicroBenchmark
  let _result: QueryResult = _BenchPq.make_null_result(50)

  fun name(): String => "ponypq/cell_string_null_50"

  fun ref apply() =>
    var r = USize(0)
    while r < _result.row_count() do
      match _result.cell_string(r, 0)
      | let v: String val => DoNotOptimise[USize](v.size())
      | None => DoNotOptimise[USize](0)
      end
      r = r + 1
    end
    DoNotOptimise.observe()

primitive _BenchPq
  // Build a result with the given row count, three string columns.
  fun make_result(rows: USize): QueryResult =>
    let columns = recover ref Array[String].>push("start_ip").>push("stop_ip").>push("country") end
    let row_list = recover ref Array[ResultRow] end
    var i = USize(0)
    while i < rows do
      let vals =
        recover ref Array[(String val | None)].>push("1.0.1.0").>push("1.0.3.255").>push("CN") end
      row_list.push(ResultRow(vals))
      i = i + 1
    end
    QueryResult(ResultStatus.command_ok(), columns, row_list, "")

  // Build a result whose single column is NULL in every row.
  fun make_null_result(rows: USize): QueryResult =>
    let columns = recover ref Array[String].>push("country") end
    let row_list = recover ref Array[ResultRow] end
    var i = USize(0)
    while i < rows do
      let vals = recover ref Array[(String val | None)].>push(None) end
      row_list.push(ResultRow(vals))
      i = i + 1
    end
    QueryResult(ResultStatus.command_ok(), columns, row_list, "")