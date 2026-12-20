use "files"
use "json"
use "llm"
use "mcpclient"
use "net"
use "render"
use "sessions"
use "tools"

actor Agent is (LlmNotify & ToolNotify & MCPStatusNotify & SessionStoreNotify)
  """
  The conversation loop: keeps the multi-turn history — append-only, so
  the server's prompt/KV cache keeps hitting on every turn — and drives
  one LLM turn at a time, executing tool-call batches between model turns.

  Main constructs the LlmClient, ToolRunner, and (optionally) MCPClient
  and SessionStore — all hold this actor's tag for callbacks — and hands
  them over with attach(). When optional services are configured, the
  first turn waits for their handshakes to settle (MCP tool list,
  restored session) so the model sees one stable tool set and the
  history is whole before it starts.
  """
  let _config: Config
  let _tui: Tui tag
  let _endpoint: LlmEndpoint val
  let _ambient: AmbientAuth
  let _history: Array[ChatMessage] = Array[ChatMessage]
  var _client: (LlmClient tag | None) = None
  var _tools: (ToolRunner tag | None) = None
  var _mcp: (MCPClient tag | None) = None
  var _mcp_enabled: Bool = false
  var _mcp_ready: Bool = false
  var _mcp_failed: Bool = false
  var _db: (SessionStore tag | None) = None
  var _db_enabled: Bool = false
  var _db_settled: Bool = false
  var _db_failed: Bool = false
  var _handshakes: USize = 0
  var _queued_input: (String val | None) = None
  var _tool_schemas: JSONArray val = ToolSchemas.all()
  var _busy: Bool = false
  var _cancelled: Bool = false
  var _auto_approve: Bool = false
  var _awaiting_confirm: Bool = false
  var _pending_calls: Array[LlmToolCall] val =
    recover val Array[LlmToolCall] end
  var _tool_index: USize = 0

  new create(
    config: Config,
    tui: Tui tag,
    endpoint: LlmEndpoint val,
    ambient: AmbientAuth)
    =>
    _config = config
    _tui = tui
    _endpoint = endpoint
    _ambient = ambient
    _auto_approve = config.auto_approve
    _history.push(SystemMessage(AgentPrompts.system()))

  be attach(client: LlmClient tag) =>
    _client = client

  be attach_tools(tools: ToolRunner tag) =>
    _tools = tools

  be attach_mcp(mcp: MCPClient tag) =>
    _mcp = mcp
    _mcp_enabled = true
    _handshakes = _handshakes + 1

  be attach_sessions(store: SessionStore tag) =>
    _db = store
    _db_enabled = true
    _handshakes = _handshakes + 1

  be user_input(text: String) =>
    """
    Handle a submitted user line.
    """
    if _busy then
      _tui.set_status("busy — wait for the current turn")
      return
    end
    if _handshakes > 0 then
      // The tool set and the history are not final until the optional
      // services settle; hold the line rather than start a turn on a
      // partial picture.
      _queued_input = text
      _tui.set_status(
        if _db_enabled and not _db_settled then
          "connecting to database..."
        else
          "connecting to MCP server..."
        end)
      return
    end
    match _client
    | let client: LlmClient tag =>
      _busy = true
      _cancelled = false
      _awaiting_confirm = false
      _pending_calls = recover val Array[LlmToolCall] end
      _tool_index = 0
      _tui.set_status("thinking...")
      let user_msg = UserMessage(text)
      _history.push(user_msg)
      _persist(user_msg)
      client.chat(_snapshot(), _tool_schemas)
    end

  // --- MCPStatusNotify ---

  be mcp_ready(schemas: JSONArray val) =>
    _mcp_ready = true
    _tool_schemas = _merge_schemas(schemas)
    _settle_handshake()

  be mcp_failed(err: String val) =>
    _mcp_failed = true
    _tui.show_error(err)
    _settle_handshake()

  // --- SessionStoreNotify ---

  be on_session_ready(
    session_id: String val,
    messages: Array[StoredMessage] val)
    =>
    _db_settled = true
    var restored: USize = 0
    for m in messages.values() do
      match _restore(m)
      | let msg: ChatMessage =>
        _history.push(msg)
        _show_restored(m)
        _track_restored(msg)
        restored = restored + 1
      | None =>
        // A malformed stored message; skip it rather than lose the turn.
        None
      end
    end
    _tui.note(
      ("session ").add(session_id).add(" — ")
        .add(restored.string()).add(" messages restored, persistence on"))
    _settle_handshake()

  be on_session_failed(err: String val) =>
    _db_settled = true
    _db_failed = true
    _tui.show_error(("persistence off: ").add(err))
    _settle_handshake()

  be on_append_failed(err: String val) =>
    // A lost message never kills the conversation; say so once.
    _tui.show_error(err)

  fun ref _settle_handshake() =>
    if _handshakes > 0 then
      _handshakes = _handshakes - 1
    end
    if _handshakes == 0 then
      _take_queued_input()
    end

  fun ref _take_queued_input() =>
    """
    Run the line the user submitted while the handshakes were pending.
    """
    match _queued_input
    | let text: String val =>
      _queued_input = None
      user_input(text)
    | None =>
      None
    end

  fun ref _merge_schemas(mcp_schemas: JSONArray val): JSONArray val =>
    """
    Built-in tools plus the MCP server's, in one immutable list.
    """
    var out = JSONArray()
    for s in _tool_schemas.values() do
      out = out.push(s)
    end
    for s in mcp_schemas.values() do
      out = out.push(s)
    end
    out

  // --- session persistence ---

  fun ref _persist(message: ChatMessage) =>
    """
    Mirror one history message into the session store, when enabled.
    The system prompt is never stored: it is regenerated on every run.
    A failed handshake disables persistence for the whole run: one
    visible error, then silence — not a failure line per message.
    """
    if _db_failed then
      return
    end
    match _db
    | let db: SessionStore tag =>
      match message
      | let um: UserMessage =>
        db.append("user", um.text, None, None)
      | let am: AssistantMessage =>
        db.append(
          "assistant",
          am.text,
          _tool_calls_json(am.tool_calls),
          None)
      | let tm: ToolMessage =>
        db.append("tool", tm.content, None, tm.tool_call_id)
      | let _: SystemMessage =>
        None
      end
    | None =>
      None
    end

  fun ref _tool_calls_json(
    calls: Array[LlmToolCall] val)
    : (String val | None)
    =>
    if calls.size() == 0 then
      return None
    end
    let triples = Array[(String val, String val, String val)](calls.size())
    for tc in calls.values() do
      triples.push((tc.id, tc.name, tc.arguments))
    end
    SessionCodec.encode(triples.clone())

  fun ref _calls_from_json(
    json: (String val | None))
    : Array[LlmToolCall] val
    =>
    match json
    | let j: String val =>
      let triples = SessionCodec.decode(j)
      let out = Array[LlmToolCall](triples.size())
      for t in triples.values() do
        out.push(LlmToolCall(t._1, t._2, t._3))
      end
      out.clone()
    | None =>
      recover val Array[LlmToolCall] end
    end

  fun ref _restore(m: StoredMessage): (ChatMessage | None) =>
    """
    One stored message back as a conversation message.
    """
    match m.role
    | "user" =>
      match m.content
      | let c: String val => UserMessage(c)
      | None => None
      end
    | "assistant" =>
      AssistantMessage(m.content, _calls_from_json(m.tool_calls_json))
    | "tool" =>
      match (m.content, m.tool_call_id)
      | (let c: String val, let id: String val) =>
        ToolMessage(id, c)
      else
        None
      end
    else
      None
    end

  fun ref _show_restored(m: StoredMessage) =>
    """
    Echo one restored message into the TUI, the way it was said.
    """
    match m.role
    | "user" =>
      match m.content
      | let c: String val =>
        _tui.restore_line("you", c)
      | None =>
        None
      end
    | "assistant" =>
      match m.tool_calls_json
      | let _: String val =>
        _tui.restore_line("agent", "[requested tool calls]")
      | None =>
        match m.content
        | let c: String val =>
          _tui.restore_line("agent", c)
        | None =>
          None
        end
      end
    | "tool" =>
      match m.content
      | let c: String val =>
        _tui.restore_line("tool", _preview(c))
      | None =>
        None
      end
    else
      None
    end

  fun ref _preview(content: String val): String val =>
    """
    The first 200 bytes of a tool result, for the restored view.
    """
    if content.size() > 200 then
      let out: String ref = String
      out.append(Text.truncate(content, 200))
      out.append("...")
      out.clone()
    else
      Text.truncate(content, 200).clone()
    end

  // --- agent-files panel ---

  fun ref _track_file(tc: LlmToolCall val) =>
    """
    write_file/edit_file touch the workspace; show the path in the
    panel. Only approved dispatches reach here, so a denied tool never
    lights up the panel.
    """
    if (tc.name == ToolNames.write_file()) or
      (tc.name == ToolNames.edit_file())
    then
      match _path_arg(tc)
      | let p: String val =>
        _tui.file_touched(_relative(p), tc.name == ToolNames.write_file())
      | None =>
        None
      end
    end

  fun ref _track_restored(msg: ChatMessage) =>
    """
    Repopulate the panel from a restored session: the tool calls that
    touched files come back with the history.
    """
    match msg
    | let am: AssistantMessage =>
      for tc in am.tool_calls.values() do
        _track_file(tc)
      end
    else
      None
    end

  fun ref _path_arg(tc: LlmToolCall val): (String val | None) =>
    match JSONParser.parse(tc.arguments)
    | let v: JSONValue =>
      match v
      | let obj: JSONObject =>
        try
          match obj("path")?
          | let s: String =>
            return s
          end
        end
      end
    | let _: JSONParseError =>
      None
    end
    None

  fun ref _relative(p: String val): String val =>
    """
    A workspace path for the panel: absolute paths inside the workspace
    become workspace-relative; anything else is shown cleaned as given.
    """
    let cleaned: String val = Path.clean(p)
    if not Path.is_abs(cleaned) then
      return cleaned
    end
    let ws: String val = _config.cwd
    if cleaned == ws then
      return "."
    end
    var prefix: String ref = String
    prefix.append(ws)
    prefix.push('/')
    if cleaned.at(prefix.clone(), 0) then
      let out: String ref = String
      out.append(cleaned.substring(prefix.size().isize()))
      out.clone()
    else
      cleaned
    end

  fun ref _snapshot(): Array[ChatMessage] val =>
    """
    An immutable copy of the history for the request.
    """
    let a = Array[ChatMessage](_history.size())
    for m in _history.values() do
      a.push(m)
    end
    a.clone()

  // --- LlmNotify ---

  be delta(text: String iso) =>
    if (not _busy) or _cancelled then
      return
    end
    _tui.agent_delta(consume text)

  be turn_complete(message: AssistantMessage val) =>
    if (not _busy) or _cancelled then
      return
    end
    _history.push(message)
    _persist(message)
    if message.tool_calls.size() > 0 then
      _pending_calls = message.tool_calls
      _tool_index = 0
      _next_tool()
    else
      _finish_turn()
    end

  be failed(err: LlmError) =>
    if (not _busy) or _cancelled then
      return
    end
    _tui.agent_done()
    _tui.show_error(ErrorText(err))
    _reset_turn()

  // --- ToolNotify ---

  be tool_result(
    tool_call_id: String val,
    name: String val,
    result: String val)
    =>
    if (not _busy) or _cancelled then
      return
    end
    let tool_msg = ToolMessage(tool_call_id, result)
    _history.push(tool_msg)
    _persist(tool_msg)
    _tool_index = _tool_index + 1
    _next_tool()

  // --- tool batch flow ---

  fun ref _next_tool() =>
    if _tool_index >= _pending_calls.size() then
      // Batch complete; continue the conversation with the results.
      _pending_calls = recover val Array[LlmToolCall] end
      _start_chat()
      return
    end
    let tc: LlmToolCall val =
      try
        _pending_calls(_tool_index)?
      else
        // Unreachable: _tool_index is bounds-checked above.
        LlmToolCall("", "", "")
      end
    if ToolNames.mutating(tc.name) and not _auto_approve then
      _awaiting_confirm = true
      _tui.show_confirmation(tc.name, _confirm_detail(tc))
    else
      _dispatch_tool(tc)
    end

  be tool_decision(approve: Bool, always: Bool) =>
    """
    The user's decision on the pending confirmation.
    """
    if not _awaiting_confirm then
      return
    end
    _awaiting_confirm = false
    if always then
      _auto_approve = true
    end
    let tc: LlmToolCall val =
      try
        _pending_calls(_tool_index)?
      else
        // Unreachable: the confirmation belongs to the current call.
        LlmToolCall("", "", "")
      end
    if approve then
      _dispatch_tool(tc)
    else
      let denial =
        ToolMessage(
          tc.id,
          "The user denied this action. Do not retry it; ask the user " +
            "what they would prefer instead.")
      _history.push(denial)
      _persist(denial)
      _tool_index = _tool_index + 1
      _next_tool()
    end

  fun ref _dispatch_tool(tc: LlmToolCall val) =>
    _tui.set_status("running ".add(tc.name))
    _track_file(tc)
    if MCPTools.is_mcp(tc.name) then
      match _mcp
      | let mcp: MCPClient tag =>
        mcp.call(tc.id, tc.name, tc.arguments)
      | None =>
        _skip_tool(tc, "The MCP client is unavailable.")
      end
    else
      match _tools
      | let tools: ToolRunner tag =>
        tools.execute(tc)
      | None =>
        _skip_tool(tc, "Tool execution is unavailable.")
      end
    end

  fun ref _skip_tool(tc: LlmToolCall val, reason: String val) =>
    _history.push(ToolMessage(tc.id, reason))
    _tool_index = _tool_index + 1
    _next_tool()

  fun ref _confirm_detail(tc: LlmToolCall val): String val =>
    """
    The key argument (path or command) for the confirmation preview.
    """
    var detail: String val = ""
    let key: String val =
      if tc.name == ToolNames.run_command() then "command" else "path" end
    match JSONParser.parse(tc.arguments)
    | let v: JSONValue =>
      match v
      | let obj: JSONObject =>
        try
          match obj(key)?
          | let s: String =>
            detail = s
          end
        end
      end
    | let _: JSONParseError =>
      None
    end
    detail

  fun ref _start_chat() =>
    _tui.set_status("thinking...")
    match _client
    | let client: LlmClient tag =>
      client.chat(_snapshot(), _tool_schemas)
    end

  fun ref _finish_turn() =>
    _tui.agent_done()
    _tui.set_status("")
    _reset_turn()

  fun ref _reset_turn() =>
    _busy = false
    _cancelled = false
    _awaiting_confirm = false
    _pending_calls = recover val Array[LlmToolCall] end
    _tool_index = 0

  be cancel() =>
    """
    Abort the in-flight turn: streaming deltas, tool results, and any
    pending confirmation are discarded.
    """
    if not _busy then
      return
    end
    _cancelled = true
    match _client
    | let client: LlmClient tag =>
      client.cancel()
    end
    _tui.agent_done()
    _tui.set_status("cancelled")
    _reset_turn()


primitive AgentPrompts
  """
  The default system prompt. A --system-prompt flag lands with a later
  phase.
  """
  fun system(): String val =>
    "You are a helpful coding assistant. Answer clearly and concisely."
