use "files"
use "json"
use "time"
use aslasql = "aslasql"

class val ImportedSession
  """
  One imported opencode session: the brain of the conversation — the
  session's identity plus its (role, content) message pairs. Tool
  payloads, reasoning, and the metadata bulk are not carried over.
  """
  let session_id: String val
  let workspace: String val
  let model: String val
  let created_ms: U64
  let messages: Array[(String val, String val)] val

  new val create(
    session_id': String val,
    workspace': String val,
    model': String val,
    created_ms': U64,
    messages': Array[(String val, String val)] val)
    =>
    session_id = session_id'
    workspace = workspace'
    model = model'
    created_ms = created_ms'
    messages = messages'


primitive OpencodeImport
  """
  Extract the brain of an exported opencode session: the conversation
  itself — user messages and the assistant's spoken text.

  Everything else stays behind: tool parts (the bulk of the bytes),
  reasoning, idle/synthetic/compaction/system chatter, costs, and token
  accounting. A 24MB export becomes a compact dialogue. Field reading
  is tolerant: `type` or `role`, `content` or `parts`, missing info
  fields fall back to the filename and empty values.
  """
  fun extract(text: String val, filename: String val): (ImportedSession val | String val) =>
    let parsed: JSONValue =
      match JSONParser.parse(text)
      | let v: JSONValue => v
      | let _: JSONParseError =>
        return "not valid JSON"
      end
    // Dual root: a {info, messages} object, or a bare message array.
    let root: (JSONObject | None) =
      match parsed
      | let obj: JSONObject => obj
      else
        None
      end

    // Session identity from info, with graceful fallbacks.
    let info: (JSONObject | None) =
      match root
      | let r: JSONObject =>
        try
          match r("info")?
          | let o: JSONObject => o
          else None
          end
        end
      | None => None
      end

    var session_id: (String val | None) = None
    var workspace: (String val | None) = None
    var model: (String val | None) = None
    var created_ms: U64 = 0
    match info
    | let i: JSONObject =>
      session_id = _string(i, "id")
      let loc: (JSONObject | None) =
        try
          match i("location")?
          | let o: JSONObject => o
          else None
          end
        end
      match loc
      | let l: JSONObject => workspace = _string(l, "directory")
      | None => None
      end
      let mdl: (JSONObject | None) =
        try
          match i("model")?
          | let o: JSONObject => o
          else None
          end
        end
      match mdl
      | let m: JSONObject => model = _string(m, "id")
      | None => None
      end
      let t: (JSONObject | None) =
        try
          match i("time")?
          | let o: JSONObject => o
          else None
          end
        end
      match t
      | let tm: JSONObject =>
        try
          match tm("created")?
          | let n: I64 =>
            if n > 0 then
              created_ms = n.u64()
            end
          end
        end
      | None => None
      end
    | None => None
    end

    let final_id: String val =
      match session_id
      | let s: String val =>
        if s.size() > 0 then s else _basename(filename) end
      | None => _basename(filename)
      end
    let final_ws: String val =
      match workspace
      | let s: String val => s
      | None => ""
      end
    let final_model: String val =
      match model
      | let s: String val => s
      | None => ""
      end
    let final_created: U64 =
      if created_ms > 0 then created_ms else Time.millis() end

    // The messages: user text and the assistant's spoken text. The
    // export may wrap them in {info, messages} or be a bare array.
    let messages = Array[(String val, String val)]
    var msg_list: (JSONArray | None) = None
    match root
    | let r: JSONObject =>
      try
        match r("messages")?
        | let a: JSONArray => msg_list = a
        end
      end
    | None => None
    end
    match msg_list
    | None =>
      // Bare array export: the root itself is the message list.
      match parsed
      | let a: JSONArray => msg_list = a
      else
        None
      end
    | let _: JSONArray => None
    end
    match msg_list
    | None =>
      return "no messages array"
    | let arr: JSONArray =>
      for item in arr.values() do
        match item
        | let m: JSONObject =>
          let kind: (String val | None) =
            match _string(m, "type")
            | let s: String val => s
            | None => _string(m, "role")
            end
          match kind
          | let k: String val =>
            if k == "user" then
              match _string(m, "text")
              | let t: String val =>
                if t.size() > 0 then
                  messages.push(("user", t))
                end
              | None => None
              end
            elseif k == "assistant" then
              // The spoken text: every text part, joined.
              let spoken = _assistant_text(m)
              if spoken.size() > 0 then
                messages.push(("assistant", spoken))
              end
            else
              // idle/synthetic/compaction/system/etc — not the brain.
              None
            end
          | None =>
            None
          end
        end
      end
    end

    ImportedSession(
      final_id,
      final_ws,
      final_model,
      final_created,
      messages.clone())

  fun _assistant_text(m: JSONObject box): String val =>
    let parts: (JSONArray | None) =
      try
        match m("content")?
        | let a: JSONArray => a
        else
          try
            match m("parts")?
            | let a: JSONArray => a
            else None
            end
          end
        end
      end
    var out: String ref = String
    match parts
    | let arr: JSONArray =>
      var first = true
      for item in arr.values() do
        match item
        | let p: JSONObject =>
          let ptype: (String val | None) =
            match _string(p, "type")
            | let s: String val => s
            | None =>
              try
                match p("kind")?
                | let s: String => s
                else None
                end
              end
            end
          match ptype
          | let t: String val =>
            if t == "text" then
              match _string(p, "text")
              | let txt: String val =>
                if txt.size() > 0 then
                  if not first then
                    out.push('\n')
                  end
                  out.append(txt)
                  first = false
                end
              | None => None
              end
            end
          | None => None
          end
        end
      end
    | None => None
    end
    out.clone()

  fun _string(obj: JSONObject box, key: String val): (String val | None) =>
    try
      match obj(key)?
      | let s: String => s
      else None
      end
    end

  fun _basename(path: String val): String val =>
    // session-<uuid>.json -> the stem; anything else: the whole name.
    var start: USize = 0
    var i: USize = 0
    while i < path.size() do
      if _byte(path, i) == 0x2F then
        start = i + 1
      end
      i = i + 1
    end
    let base = String
    base.append(path.substring(start.isize()))
    let b: String val = base.clone()
    if b.size() > 5 then
      if _byte(b, b.size() - 5) == 0x2E then
        // '.json'
        return b.substring(0, (b.size() - 5).isize())
      end
    end
    b

  fun _byte(s: String box, i: USize): U8 =>
    try
      s(i)?
    else
      0
    end


actor SessionImporter is (aslasql.ConnectNotify & aslasql.RowsNotify)
  """
  Batch import for `--import <path>`: every export file becomes one
  session in the store — brain-only, via OpencodeImport.extract.

  Owns its own aslasql connection (the live SessionStore is not part of
  import mode). Prints a per-file report as it goes, a summary at the
  end, then exits: imported sessions keep their original creation time
  so `--resume` ordering stays truthful.
  """
  let _auth: AmbientAuth
  let _out: OutStream
  let _db: aslasql.Database
  let _files: Array[String val] val
  var _file_index: USize = 0
  var _current: (ImportedSession val | None) = None
  var _msg_index: USize = 0
  // Stage: 1 create sessions table, 2 create messages table,
  // 4 delete any old copy of the session, 5 insert the session row,
  // 6 insert messages (one per round trip; _msg_index walks them).
  var _stage: USize = 0
  var _ok: USize = 0
  var _failed: USize = 0

  new create(
    auth: AmbientAuth,
    out: OutStream,
    conninfo: String val,
    files: Array[String val] val)
    =>
    _auth = auth
    _out = out
    _db = aslasql.Database(out)
    _files = files
    _db.connect(conninfo, this)

  // --- aslasql.ConnectNotify ---

  be on_connect(success: Bool, message: String) =>
    if not success then
      _fail(("database connect failed: ").add(message))
      _finish()
      return
    end
    _stage = 1
    _db.query(_create_sessions_sql(), this)

  // --- aslasql.RowsNotify ---

  be on_rows(rows: aslasql.Rows val) =>
    match _stage
    | 1 =>
      _stage = 2
      _db.query(_create_messages_sql(), this)
    | 2 =>
      _process_file()
    | 4 =>
      _stage = 5
      match _current
      | let s: ImportedSession val =>
        _db.query_params(
          "INSERT INTO aslaccoder_sessions " +
          "(id, workspace, model, created_at) " +
          "VALUES ($1, $2, $3, to_timestamp(cast($4 as double precision)))",
          _session_params(s),
          this)
      | None =>
        _stage_error()
      end
    | 5 =>
      _stage = 6
      _msg_index = 0
      _insert_message()
    | 6 =>
      _msg_index = _msg_index + 1
      _insert_message()
    else
      _stage_error()
    end

  be on_query_error(message: String) =>
    match _stage
    | 1 | 2 =>
      // Schema failure: nothing can be imported.
      _fail(("schema setup failed: ").add(message))
      _finish()
    | 4 | 5 | 6 =>
      match _current
      | let s: ImportedSession val =>
        _failed = _failed + 1
        _out.print(("failed: ").add(s.session_id).add(": ").add(message))
      | None =>
        _failed = _failed + 1
        _out.print(("failed: ").add(message))
      end
      _next_file()
    else
      _stage_error()
    end

  // --- internals ---

  fun ref _process_file() =>
    if _file_index >= _files.size() then
      _finish()
      return
    end
    let path: String val =
      try
        _files(_file_index)?
      else
        // Unreachable: _file_index is bounds-checked above.
        ""
      end
    match _read_and_parse(path)
    | let err: String val =>
      _failed = _failed + 1
      _out.print(("failed: ").add(path).add(": ").add(err))
      _next_file()
    | let imported: ImportedSession val =>
      _current = imported
      _stage = 4
      _db.query_params(
        "DELETE FROM aslaccoder_sessions WHERE id = $1",
        _one_param(imported.session_id),
        this)
    end

  fun ref _read_and_parse(path: String val): (ImportedSession val | String val) =>
    let fp = FilePath(FileAuth(_auth), path)
    if not fp.exists() then
      return "file not found"
    end
    match OpenFile(fp)
    | let f: File =>
      // 64MB cap: the example export is 24.5MB; anything larger is not
      // a session export.
      let content: String val = f.read_string(67108864)
      OpencodeImport.extract(content, path)
    | let _: FileErrNo =>
      "could not open file"
    end

  fun ref _insert_message() =>
    match _current
    | let s: ImportedSession val =>
      if _msg_index < s.messages.size() then
        let entry: (String val, String val) =
          try
            s.messages(_msg_index)?
          else
            // Unreachable: _msg_index is bounds-checked above.
            ("", "")
          end
        let params = Array[(String val | None)](6)
        params.push(s.session_id)
        params.push(_msg_index.string())
        params.push(entry._1)
        params.push(entry._2)
        params.push(None)
        params.push(None)
        _db.query_params(
          "INSERT INTO aslaccoder_messages " +
          "(session_id, seq, role, content, tool_calls, tool_call_id) " +
          "VALUES ($1, $2, $3, $4, $5, $6)",
          params.clone(),
          this)
      else
        // Messages done: report and move on.
        _ok = _ok + 1
        _out.print(
          ("imported: ").add(s.session_id).add(" (")
            .add(s.messages.size().string()).add(" messages)")
        )
        _next_file()
      end
    | None =>
      _stage_error()
    end

  fun ref _next_file() =>
    _file_index = _file_index + 1
    _current = None
    _stage = 2
    _process_file()

  fun ref _finish() =>
    _out.print("")
    _out.print(
      ("done: ").add(_ok.string()).add(" imported, ")
        .add(_failed.string()).add(" failed"))
    _out.flush()
    if _failed > 0 then
      _Exit(1)
    else
      _Exit(0)
    end

  fun ref _fail(msg: String val) =>
    _out.print(("error: ").add(msg))

  fun ref _stage_error() =>
    _failed = _failed + 1
    _out.print("failed: internal stage error")
    _next_file()

  fun _session_params(s: ImportedSession val): Array[(String val | None)] val =>
    let params = Array[(String val | None)](4)
    params.push(s.session_id)
    params.push(s.workspace)
    params.push(s.model)
    params.push((s.created_ms / 1000).string())
    params.clone()

  fun _one_param(v: String val): Array[(String val | None)] val =>
    let params = Array[(String val | None)](1)
    params.push(v)
    params.clone()

  // Keep in sync with SessionStore's schema — the importer creates the
  // same tables so a store can be initialized by either path.
  fun _create_sessions_sql(): String val =>
    "CREATE TABLE IF NOT EXISTS aslaccoder_sessions (" +
    "id TEXT PRIMARY KEY, " +
    "workspace TEXT NOT NULL, " +
    "model TEXT NOT NULL, " +
    "created_at TIMESTAMPTZ NOT NULL DEFAULT now(), " +
    "updated_at TIMESTAMPTZ NOT NULL DEFAULT now())"

  fun _create_messages_sql(): String val =>
    "CREATE TABLE IF NOT EXISTS aslaccoder_messages (" +
    "session_id TEXT NOT NULL REFERENCES aslaccoder_sessions(id) " +
    "ON DELETE CASCADE, " +
    "seq INTEGER NOT NULL, " +
    "role TEXT NOT NULL, " +
    "content TEXT, " +
    "tool_calls TEXT, " +
    "tool_call_id TEXT, " +
    "PRIMARY KEY (session_id, seq))"