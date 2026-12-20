// Core SQL generation: turn parsed rows into INSERT statements. The conversion
// is pure — it takes already-split fields and returns SQL text — so the parsing
// (CSV/JSON) and the emission stay separate and each is testable on its own. A
// primitive so the helpers are callable without an instance. Builders return a
// ref String: the SQL is a one-shot result the caller prints or hands to the
// database, not shared data, so immutable val is not needed and avoids forcing
// every captured argument through a recover block.
primitive _SqlGen
  // Escape a value for use inside a single-quoted SQL literal. A single quote
  // is doubled (''), which is the SQL standard escape; backslashes and other
  // characters pass through unchanged.
  fun quote(value: String box): String ref =>
    let out = String(value.size() + 2)
    out.push('\'')
    for c in value.values() do
      if c == '\'' then
        out.push('\'')
      end
      out.push(c)
    end
    out.push('\'')
    out

  // Render one row as a SQL VALUES tuple: ('v1','v2','v3').
  fun values_tuple(fields: Array[String ref] box): String ref =>
    let out = String()
    out.push('(')
    var i = USize(0)
    while i < fields.size() do
      if i > 0 then
        out.push(',')
      end
      out.append(quote(try fields(i)? else "" end))
      i = i + 1
    end
    out.push(')')
    out

  // Render one batch of rows as a single multi-row INSERT statement of the form
  // INSERT INTO "table" ("col1","col2") VALUES ('a','b'), ('c','d');
  // Returns None when there are no rows, so the caller can skip empty batches.
  fun insert_batch(
    table: String box,
    columns: Array[String] box,
    rows: Array[Array[String ref] box] box
  ): (String ref | None) =>
    if rows.size() == 0 then
      return None
    end
    let out = String()
    out.append("INSERT INTO ")
    out.append(quote_id(table))
    out.append(" (")
    var c = USize(0)
    while c < columns.size() do
      if c > 0 then
        out.push(',')
      end
      out.append(quote_id(try columns(c)? else "" end))
      c = c + 1
    end
    out.push(')')
    out.append(" VALUES")
    var r = USize(0)
    while r < rows.size() do
      if r > 0 then
        out.push(',')
      end
      out.push('\n')
      out.append(values_tuple(try rows(r)? else recover Array[String ref] end end))
      r = r + 1
    end
    out.push(';')
    out

  // Split rows into batches of at most batch_size rows each, rendering each
  // batch as one INSERT statement, joined by newlines. batch_size must be at
  // least 1; a value larger than the row count yields a single batch.
  fun insert_batches(
    table: String box,
    columns: Array[String] box,
    rows: Array[Array[String ref] box] box,
    batch_size: USize
  ): String ref =>
    let effective =
      if batch_size == 0 then rows.size()
      elseif batch_size > rows.size() then rows.size()
      else batch_size
      end
    let out = String()
    var start = USize(0)
    while start < rows.size() do
      var end_idx = start + effective
      if end_idx > rows.size() then
        end_idx = rows.size()
      end
      let batch = Array[Array[String ref] box]()
      var i = start
      while i < end_idx do
        batch.push(try rows(i)? else recover Array[String ref] end end)
        i = i + 1
      end
      match \exhaustive\ insert_batch(table, columns, batch)
      | let stmt: String ref =>
        if out.size() > 0 then
          out.push('\n')
        end
        out.append(stmt)
      | None => None
      end
      start = end_idx
    end
    out

  // Quote a SQL identifier (table or column name) with double quotes, doubling
  // any embedded double quote. Used so reserved words and mixed case are safe.
  fun quote_id(name: String box): String ref =>
    let out = String(name.size() + 2)
    out.push('"')
    for c in name.values() do
      if c == '"' then
        out.push('"')
      end
      out.push(c)
    end
    out.push('"')
    out