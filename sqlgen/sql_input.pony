// Input adapters: turn raw CSV text or JSON into rows of string fields. Each
// returns (rows | error) so a malformed input is reported as a value rather than
// raising. CSV parsing handles quoted fields with embedded commas and doubled
// quotes; JSON parsing accepts an array of objects (one per row) or an array of
// arrays (positional fields). A primitive so the parsers are callable without an
// instance.
use "json"

primitive _SqlInput
  // Parse CSV text into rows. When `has_header` is true the first line names the
  // columns and is dropped from the rows; otherwise every line is a row. Fields
  // may be quoted with double quotes; a doubled quote inside a quoted field is a
  // literal quote, and a quoted field may contain commas and newlines.
  fun csv(text: String box, has_header: Bool): (Array[Array[String ref] box] box | String) =>
    let rows = Array[Array[String ref] box]()
    let fields = Array[String ref]()
    var field = String()
    var in_quotes = false
    var i = USize(0)
    let n = text.size()
    var first_line = true
    while i < n do
      let c =
        try text(i)?
        else break
        end
      if in_quotes then
        if c == '"' then
          // A doubled quote is a literal quote; a single quote ends the field.
          if (i + 1) < n then
            let next =
              try text(i + 1)?
              else break
              end
            if next == '"' then
              field.push('"')
              i = i + 1
            else
              in_quotes = false
            end
          else
            in_quotes = false
          end
        else
          field.push(c)
        end
      elseif c == '"' then
        in_quotes = true
      elseif c == ',' then
        fields.push(consume field)
        field = String()
      elseif (c == '\n') or (c == '\r') then
        // End of a record. Handle CRLF by skipping a following LF.
        fields.push(consume field)
        field = String()
        if (c == '\r') and ((i + 1) < n) then
          let next =
            try text(i + 1)?
            else break
            end
          if next == '\n' then
            i = i + 1
          end
        end
        if not (first_line and has_header) then
          rows.push(fields.clone())
        end
        first_line = false
        fields.clear()
      else
        field.push(c)
      end
      i = i + 1
    end
    // Flush a trailing field/row with no final newline.
    if (field.size() > 0) or (fields.size() > 0) then
      fields.push(consume field)
      if not (first_line and has_header) then
        rows.push(fields.clone())
      end
    end
    rows

  // Parse JSON text into rows. Accepts a top-level array whose elements are
  // either objects or arrays. Object rows are mapped by column name: each column
  // is looked up in the object, so the field order follows `columns` regardless
  // of the object's key order. Array rows are taken positionally. A missing key
  // becomes an empty field. Returns an error string when the JSON is malformed
  // or not an array of the right shape.
  fun json(
    text: String box,
    columns: Array[String] box
  ): (Array[Array[String ref] box] box | String) =>
    let rows = Array[Array[String ref] box]()
    match \exhaustive\ JSONParser.parse(text.clone())
    | let value: JSONValue =>
      match value
      | let arr: JSONArray =>
        for elem in arr.values() do
          match elem
          | let obj: JSONObject =>
            let fields = Array[String ref]()
            var ci = USize(0)
            while ci < columns.size() do
              let col =
                try columns(ci)?
                else ""
                end
              let field = String()
              if obj.contains(col) then
                try field.append(stringify(obj(col)?)) end
              end
              fields.push(consume field)
              ci = ci + 1
            end
            rows.push(fields)
          | let elem_arr: JSONArray =>
            let fields = Array[String ref]()
            for elem2 in elem_arr.values() do
              fields.push(stringify(elem2))
            end
            rows.push(fields)
          else
            return "JSON row is not an object or array"
          end
        end
        rows
      else
        return "JSON top level is not an array"
      end
    | let err: JSONParseError =>
      return "JSON parse error: " + err.string()
    end

  // Render a JSON value as a plain string for use as a SQL field value. Strings
  // are taken as-is; numbers and booleans use their text form; null becomes the
  // empty string. Builds into a fresh ref String so the result has the same
  // capability as the CSV fields it sits beside.
  fun stringify(value: JSONValue): String ref =>
    let out = String()
    match value
    | let s: String => out.append(s)
    | let i: I64 => out.append(i.string())
    | let f: F64 => out.append(f.string())
    | let b: Bool => out.append(b.string())
    | None => None
    else
      None
    end
    out