use "aslasql"
use "collections"
use "json"
use "time"

primitive Sql
  """
  SQL literal helpers. The driver runs SQL strings — it has no bind
  parameters — so every value is quoted here. Single quotes are doubled;
  backslashes stay literal under the default standard_conforming_strings
  setting, which is the assumption this relies on.
  """
  fun quote(value: String val): String val =>
    let out: String ref = String
    out.push('\'')
    for ch in value.values() do
      if ch == 0x27 then
        out.push('\'')
      end
      out.push(ch)
    end
    out.push('\'')
    out.clone()

  fun text(value: (String val | None)): String val =>
    """
    A quoted literal, or the NULL keyword.
    """
    match value
    | let s: String val => quote(s)
    | None => "NULL"
    end


primitive SessionCodec
  """
  Tool-call lists as JSON for the messages table: an array of
  {id, name, arguments} objects. Pure, so the wire format is unit
  tested without a database.
  """
  fun encode(
    calls: Array[(String val, String val, String val)] val)
    : String val
    =>
    var arr = JSONArray()
    for c in calls.values() do
      arr = arr.push(
        JSONObject()
          .update("id", c._1)
          .update("name", c._2)
          .update("arguments", c._3))
    end
    JSONPrinter.print(arr).clone()

  fun decode(
    json: String val)
    : Array[(String val, String val, String val)] val
    =>
    """
    The inverse of encode; entries that are not complete triples are
    skipped, and anything unparseable yields an empty list.
    """
    let out = Array[(String val, String val, String val)]
    match JSONParser.parse(json)
    | let v: JSONValue =>
      match v
      | let arr: JSONArray =>
        for item in arr.values() do
          match item
          | let obj: JSONObject =>
            match _str(obj, "id")
            | let id: String val =>
              match _str(obj, "name")
              | let name: String val =>
                match _str(obj, "arguments")
                | let args: String val =>
                  out.push((id, name, args))
                | None =>
                  None
                end
              | None =>
                None
              end
            | None =>
              None
            end
          end
        end
      end
    | let _: JSONParseError =>
      None
    end
    out.clone()

  fun _str(obj: JSONObject box, key: String val): (String val | None) =>
    try
      match obj(key)?
      | let s: String => s
      else
        None
      end
    end


class val StoredMessage
  """
  One persisted conversation message. The system prompt is not stored:
  the agent regenerates it on every run.
  """
  let role: String val
  let content: (String val | None)
  let tool_calls_json: (String val | None)
  let tool_call_id: (String val | None)

  new val create(
    role': String val,
    content': (String val | None),
    tool_calls_json': (String val | None),
    tool_call_id': (String val | None))
    =>
    role = role'
    content = content'
    tool_calls_json = tool_calls_json'
    tool_call_id = tool_call_id'


interface SessionStoreNotify
  """
  The agent is told when the session is ready — with any restored
  messages — or why persistence is unavailable. Append failures are
  reported separately: a lost message never kills the conversation.
  """
  be on_session_ready(
    session_id: String val,
    messages: Array[StoredMessage] val)
  be on_session_failed(err: String val)
  be on_append_failed(err: String val)


actor SessionStore is (ConnectNotify & RowsNotify)
  """
  Conversation persistence in PostgreSQL through aslasql.

  Connects on creation, ensures the two tables exist, then either
  resumes the most recent session for this workspace or starts a new
  one, and tells the agent when it is ready. Appends are only accepted
  once the session is ready; the agent gates its first turn on that.

  The phase counter tracks which query is in flight, because aslasql
  delivers every result through the same on_rows callback:

    1  CREATE TABLE aslaccoder_sessions in flight
    2  CREATE TABLE aslaccoder_messages in flight
    3  resume: session lookup in flight
    4  resume: message load in flight
    5  INSERT of a fresh session in flight
    6  ready — append acknowledgements flow through here
  """
  let _db: Database
  let _workspace: String val
  let _model: String val
  let _resume: Bool
  let _notify: SessionStoreNotify tag
  var _session_id: (String val | None) = None
  var _pending_id: (String val | None) = None
  var _seq: USize = 0
  var _phase: USize = 0

  new create(
    out: OutStream,
    conninfo: String val,
    workspace: String val,
    model: String val,
    resume: Bool,
    notify: SessionStoreNotify tag)
    =>
    _db = Database(out)
    _workspace = workspace
    _model = model
    _resume = resume
    _notify = notify
    _db.connect(conninfo, this)

  // --- aslasql.ConnectNotify ---

  be on_connect(success: Bool, message: String) =>
    if not success then
      _notify.on_session_failed(
        ("database connect failed: ").add(message))
      return
    end
    _phase = 1
    _db.query(_create_sessions_sql(), this)

  // --- aslasql.RowsNotify ---

  be on_rows(rows: Rows val) =>
    match _phase
    | 1 =>
      _phase = 2
      _db.query(_create_messages_sql(), this)
    | 2 =>
      if _resume then
        _phase = 3
        _db.query(_find_session_sql(), this)
      else
        _new_session()
      end
    | 3 =>
      // The newest session for this workspace, if there is one.
      let id: (String val | None) =
        if rows.row_count() > 0 then
          try
            match rows.rows()(0)?.cell(0)?
            | let s: String val => s
            else
              None
            end
          end
        else
          None
        end
      match id
      | let sid: String val =>
        _pending_id = sid
        _phase = 4
        _db.query(_load_messages_sql(sid), this)
      | None =>
        // Nothing to resume: start fresh.
        _new_session()
      end
    | 4 =>
      match _pending_id
      | let sid: String val =>
        _session_id = sid
        _seq = rows.row_count()
        _phase = 6
        _notify.on_session_ready(sid, _stored_messages(rows))
      | None =>
        _notify.on_session_failed("session lookup lost the session id")
      end
    | 5 =>
      match _session_id
      | let sid: String val =>
        _phase = 6
        let empty = Array[StoredMessage]
        _notify.on_session_ready(sid, empty.clone())
      | None =>
        _notify.on_session_failed("session insert lost the session id")
      end
    else
      // Phase 6: an append was acknowledged. Phase 0: unreachable.
      None
    end

  be on_query_error(message: String) =>
    if _phase == 6 then
      _notify.on_append_failed(("could not save message: ").add(message))
    else
      _notify.on_session_failed(("database error: ").add(message))
    end

  /// Persist one message. Only valid once the session is ready.
  be append(
    role: String val,
    content: (String val | None),
    tool_calls_json: (String val | None),
    tool_call_id: (String val | None))
    =>
    match _session_id
    | let sid: String val =>
      if _phase != 6 then
        _notify.on_append_failed("session is not ready")
        return
      end
      let seq = _seq
      _seq = _seq + 1
      _db.query(
        _append_sql(sid, seq, role, content, tool_calls_json, tool_call_id),
        this)
    | None =>
      _notify.on_append_failed("session is not ready")
    end

  // --- internals ---

  fun ref _new_session() =>
    let id: String ref = String
    id.append("s-")
    id.append(Time.millis().string())
    let sid: String val = id.clone()
    _session_id = sid
    _phase = 5
    let sql: String ref = String
    sql.append("INSERT INTO aslaccoder_sessions (id, workspace, model) VALUES (")
    sql.append(Sql.quote(sid))
    sql.append(", ")
    sql.append(Sql.quote(_workspace))
    sql.append(", ")
    sql.append(Sql.quote(_model))
    sql.append(")")
    _db.query(sql.clone(), this)

  fun _stored_messages(rows: Rows val): Array[StoredMessage] val =>
    let out = Array[StoredMessage](rows.row_count())
    for row in rows.rows().values() do
      match _stored_from(row)
      | let m: StoredMessage =>
        out.push(m)
      | None =>
        // A malformed row; skip it rather than lose the session.
        None
      end
    end
    out.clone()

  fun _stored_from(row: Row): (StoredMessage | None) =>
    let role: (String val | None) = _cell(row, 0)
    match role
    | let r: String val =>
      StoredMessage(
        r,
        _cell(row, 1),
        _cell(row, 2),
        _cell(row, 3))
    | None =>
      None
    end

  fun _cell(row: Row, idx: USize): (String val | None) =>
    try
      row.cell(idx)?
    end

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

  fun _find_session_sql(): String val =>
    "SELECT id FROM aslaccoder_sessions WHERE workspace = " +
    Sql.quote(_workspace) + " ORDER BY updated_at DESC LIMIT 1"

  fun _load_messages_sql(session_id: String val): String val =>
    "SELECT role, content, tool_calls, tool_call_id " +
    "FROM aslaccoder_messages WHERE session_id = " +
    Sql.quote(session_id) + " ORDER BY seq"

  fun _append_sql(
    session_id: String val,
    seq: USize,
    role: String val,
    content: (String val | None),
    tool_calls_json: (String val | None),
    tool_call_id: (String val | None))
    : String val
    =>
    // Two statements in one simple-query round trip: the INSERT
    // carries the message, the UPDATE keeps updated_at current so
    // "most recent session" stays meaningful.
    "INSERT INTO aslaccoder_messages " +
    "(session_id, seq, role, content, tool_calls, tool_call_id) VALUES (" +
    Sql.quote(session_id) + ", " +
    seq.string() + ", " +
    Sql.quote(role) + ", " +
    Sql.text(content) + ", " +
    Sql.text(tool_calls_json) + ", " +
    Sql.text(tool_call_id) +
    "); UPDATE aslaccoder_sessions SET updated_at = now() WHERE id = " +
    Sql.quote(session_id)