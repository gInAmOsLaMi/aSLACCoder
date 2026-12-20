use ".."
use "pony_bench"
use "collections"

// Microbenchmarks for sqlgen's public conversion API. These run millions of
// times over string processing, which is exactly what pony_bench measures. They
// exercise the entry points a caller actually uses (SqlGen.csv / SqlGen.json)
// rather than the package-private parsing and emission helpers. Build WITHOUT
// --debug (a debug build disables optimizations and warns that timings are
// untrustworthy) and run with --ponynoyield for stable numbers.
actor Main is BenchmarkList
  new create(env: Env) =>
    PonyBench(env, this)

  fun tag benchmarks(bench: PonyBench) =>
    bench(_CsvToSqlPlain)
    bench(_CsvToSqlQuoted)
    bench(_CsvToSqlSmallBatch)
    bench(_JsonToSqlObjects)
    bench(_JsonToSqlArrays)
    bench(_CsvToSqlLargeBatch)

// Convert a plain CSV blob (no quoted fields) in one batch.
class iso _CsvToSqlPlain is MicroBenchmark
  let _text: String val = _BenchData.plain_csv(1000)
  let _columns: Array[String] val = _BenchData.geo_columns()

  fun name(): String => "sqlgen/csv_to_sql_plain_1000"

  fun ref apply() =>
    match SqlGen.csv(_text, "geoip", _columns, false, 0)
    | let sql: String val =>
      DoNotOptimise[USize](sql.size())
    | let err: SqlGenError =>
      DoNotOptimise[USize](0)
    end
    DoNotOptimise.observe()

// Convert a CSV blob whose fields are quoted (exercises the quote state machine
// inside the parser, end to end through conversion).
class iso _CsvToSqlQuoted is MicroBenchmark
  let _text: String val = _BenchData.quoted_csv(1000)
  let _columns: Array[String] val = _BenchData.geo_columns()

  fun name(): String => "sqlgen/csv_to_sql_quoted_1000"

  fun ref apply() =>
    match SqlGen.csv(_text, "geoip", _columns, false, 0)
    | let sql: String val =>
      DoNotOptimise[USize](sql.size())
    | let err: SqlGenError =>
      DoNotOptimise[USize](0)
    end
    DoNotOptimise.observe()

// Convert with a small batch size, exercising the batch-splitting path.
class iso _CsvToSqlSmallBatch is MicroBenchmark
  let _text: String val = _BenchData.plain_csv(1000)
  let _columns: Array[String] val = _BenchData.geo_columns()

  fun name(): String => "sqlgen/csv_to_sql_batch_10"

  fun ref apply() =>
    match SqlGen.csv(_text, "geoip", _columns, false, 10)
    | let sql: String val =>
      DoNotOptimise[USize](sql.size())
    | let err: SqlGenError =>
      DoNotOptimise[USize](0)
    end
    DoNotOptimise.observe()

// Convert a large batch (one INSERT for all rows).
class iso _CsvToSqlLargeBatch is MicroBenchmark
  let _text: String val = _BenchData.plain_csv(5000)
  let _columns: Array[String] val = _BenchData.geo_columns()

  fun name(): String => "sqlgen/csv_to_sql_batch_5000"

  fun ref apply() =>
    match SqlGen.csv(_text, "geoip", _columns, false, 0)
    | let sql: String val =>
      DoNotOptimise[USize](sql.size())
    | let err: SqlGenError =>
      DoNotOptimise[USize](0)
    end
    DoNotOptimise.observe()

// Convert a JSON array of objects, mapped by column name.
class iso _JsonToSqlObjects is MicroBenchmark
  let _text: String val = _BenchData.objects_json(500)
  let _columns: Array[String] val = _BenchData.geo_columns()

  fun name(): String => "sqlgen/json_to_sql_objects_500"

  fun ref apply() =>
    match SqlGen.json(_text, "geoip", _columns, 0)
    | let sql: String val =>
      DoNotOptimise[USize](sql.size())
    | let err: SqlGenError =>
      DoNotOptimise[USize](0)
    end
    DoNotOptimise.observe()

// Convert a JSON array of arrays, taken positionally.
class iso _JsonToSqlArrays is MicroBenchmark
  let _text: String val = _BenchData.arrays_json(500)
  let _columns: Array[String] val = _BenchData.geo_columns()

  fun name(): String => "sqlgen/json_to_sql_arrays_500"

  fun ref apply() =>
    match SqlGen.json(_text, "geoip", _columns, 0)
    | let sql: String val =>
      DoNotOptimise[USize](sql.size())
    | let err: SqlGenError =>
      DoNotOptimise[USize](0)
    end
    DoNotOptimise.observe()

primitive _BenchData
  fun geo_columns(): Array[String] val =>
    recover val Array[String].>push("start_ip").>push("stop_ip").>push("country") end

  fun plain_csv(rows: USize): String val =>
    recover val
      let out = String()
      var i = USize(0)
      while i < rows do
        out.append("1.0.1.0,1.0.3.255,CN\n")
        i = i + 1
      end
      out
    end

  fun quoted_csv(rows: USize): String val =>
    recover val
      let out = String()
      var i = USize(0)
      while i < rows do
        out.append("\"1.0.1.0\",\"1.0.3.255\",\"CN\"\n")
        i = i + 1
      end
      out
    end

  fun objects_json(rows: USize): String val =>
    recover val
      let out = String()
      out.push('[')
      var i = USize(0)
      while i < rows do
        if i > 0 then
          out.push(',')
        end
        out.append("{\"start_ip\":\"1.0.1.0\",\"stop_ip\":\"1.0.3.255\",\"country\":\"CN\"}")
        i = i + 1
      end
      out.push(']')
      out
    end

  fun arrays_json(rows: USize): String val =>
    recover val
      let out = String()
      out.push('[')
      var i = USize(0)
      while i < rows do
        if i > 0 then
          out.push(',')
        end
        out.append("[\"1.0.1.0\",\"1.0.3.255\",\"CN\"]")
        i = i + 1
      end
      out.push(']')
      out
    end