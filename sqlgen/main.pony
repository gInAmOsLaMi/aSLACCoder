use "files"
use "pony_test"

// Command-line entry point. Reads an input file (CSV or JSON), converts it to
// INSERT statements for the named table and columns, and writes the SQL to
// stdout. Usage:
//
//   sqlgen csv  <table> <col1,col2,...> [--header] [--batch N] <input.csv>
//   sqlgen json <table> <col1,col2,...> [--batch N]            <input.json>
//
// --header drops the first CSV line as column names. --batch caps the rows per
// INSERT statement (0 or omitted means one batch). On error the message goes to
// stderr and the exit code is non-zero.
//
// The actor is also the test harness, so the tool and its tests share one Main
// (a package may define only one). Conversion runs when the first argument is a
// format (csv or json); anything else — no arguments, a test flag such as
// --sequential or --only, or an unknown option — runs the test suite instead.
// The test list lives in _test.pony.
actor Main is TestList
  new create(env: Env) =>
    let args = env.args
    let first =
      try args(1)?
      else ""
      end
    if (first != "csv") and (first != "json") then
      // Not a conversion invocation; run the tests.
      PonyTest(env, this)
      return
    end
    // args(0) is the program name; the rest are ours.
    if args.size() < 4 then
      usage(env)
      env.exitcode(1)
      return
    end

    // The size check above guarantees these indices exist; the partial apply is
    // handled defensively so the constructor stays total.
    let format =
      try
        args(1)?
      else
        usage(env)
        env.exitcode(1)
        return
      end
    let table =
      try
        args(2)?
      else
        usage(env)
        env.exitcode(1)
        return
      end
    let columns =
      try
        args(3)?.split(",").clone()
      else
        usage(env)
        env.exitcode(1)
        return
      end
    var has_header = false
    var batch_size = USize(0)
    var input_path: (String val | None) = None

    var i = USize(4)
    while i < args.size() do
      let arg =
        try args(i)?
        else break
        end
      if arg == "--header" then
        has_header = true
      elseif arg == "--batch" then
        if (i + 1) < args.size() then
          let next =
            try args(i + 1)?
            else "0"
            end
          batch_size =
            try next.usize()?
            else
              env.err.print("sqlgen: --batch needs a number")
              env.exitcode(1)
              return
            end
          i = i + 1
        else
          env.err.print("sqlgen: --batch needs a number")
          env.exitcode(1)
          return
        end
      else
        input_path = arg
      end
      i = i + 1
    end

    if (format != "csv") and (format != "json") then
      env.err.print("sqlgen: format must be csv or json, got " + format)
      env.exitcode(1)
      return
    end

    match \exhaustive\ input_path
    | let path: String val =>
      match \exhaustive\ read_file(env, path)
      | let text: String val =>
        // columns is consumed by the single conversion call below; the format
        // was validated above so exactly one adapter runs.
        let result =
          if format == "csv" then
            SqlGen.csv(text, table, consume columns, has_header, batch_size)
          else
            SqlGen.json(text, table, consume columns, batch_size)
          end
        match \exhaustive\ result
        | let sql: String val =>
          env.out.print(sql)
        | let err: SqlGenError =>
          env.err.print("sqlgen: " + err.string())
          env.exitcode(1)
          return
        end
      | None =>
        env.err.print("sqlgen: could not read input file: " + path)
        env.exitcode(1)
        return
      end
    | None =>
      env.err.print("sqlgen: missing input file")
      env.exitcode(1)
      return
    end

  // TestList harness constructors. make() is the no-Env form the test runner
  // uses; tests() registers the suite defined in _test.pony.
  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    _SqlGenTests.register(test)

  // Read a whole file into a String val, or None when it cannot be opened. The
  // caller reports the failure; the specific errno is not surfaced.
  fun read_file(env: Env, path: String): (String val | None) =>
    let fp = FilePath(FileAuth(env.root), path)
    match OpenFile(fp)
    | let f: File => f.read_string(f.size())
    else
      None
    end

  fun usage(env: Env) =>
    env.err.print("usage: sqlgen csv  <table> <col1,col2,...> [--header] [--batch N] <input.csv>")
    env.err.print("       sqlgen json <table> <col1,col2,...> [--batch N] <input.json>")