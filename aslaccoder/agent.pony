use "json"
use "llm"
use "mcpclient"
use "net"
use "tools"

actor Agent is (LlmNotify & ToolNotify & MCPStatusNotify)
  """
  The conversation loop: keeps the multi-turn history — append-only, so
  the server's prompt/KV cache keeps hitting on every turn — and drives
  one LLM turn at a time, executing tool-call batches between model turns.

  Main constructs the LlmClient, ToolRunner, and (optionally) MCPClient
  — all hold this actor's tag for callbacks — and hands them over with
  attach(). When an MCP server is configured, the first turn waits for
  its tool list so the model sees one stable tool set for the whole
  conversation.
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

  be user_input(text: String) =>
    """
    Handle a submitted user line.
    """
    if _busy then
      _tui.set_status("busy — wait for the current turn")
      return
    end
    if _mcp_enabled and not _mcp_ready and not _mcp_failed then
      // The tool set is not fixed until the MCP handshake settles; hold
      // the line rather than offer the model a partial tool list.
      _queued_input = text
      _tui.set_status("connecting to MCP server...")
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
      _history.push(UserMessage(text))
      client.chat(_snapshot(), _tool_schemas)
    end

  // --- MCPStatusNotify ---

  be mcp_ready(schemas: JSONArray val) =>
    _mcp_ready = true
    _tool_schemas = _merge_schemas(schemas)
    _take_queued_input()

  be mcp_failed(err: String val) =>
    _mcp_failed = true
    _tui.show_error(err)
    _take_queued_input()

  fun ref _take_queued_input() =>
    """
    Run the line the user submitted while the MCP handshake was pending.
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
    _history.push(ToolMessage(tool_call_id, result))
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
      _history.push(
        ToolMessage(
          tc.id,
          "The user denied this action. Do not retry it; ask the user " +
            "what they would prefer instead."))
      _tool_index = _tool_index + 1
      _next_tool()
    end

  fun ref _dispatch_tool(tc: LlmToolCall val) =>
    _tui.set_status("running ".add(tc.name))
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
