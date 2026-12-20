use "backpressure"
use "collections"
use "files"
use "json"
use "process"
use "tools"

interface MCPStatusNotify
  """
  The agent is told once, at startup, about the MCP server's tools — or
  why the server is unavailable.
  """
  be mcp_ready(schemas: JSONArray val)
  be mcp_failed(err: String val)


primitive MCPTools
  """
  Naming and translation for MCP tools.

  MCP tools are exposed to the model under the server's prefix, which
  keeps them from colliding with the built-in tool names and lets the
  agent route them back to the MCP client. The translation functions
  are pure so the wire shapes can be unit-tested without a server.
  """
  fun prefix(): String val => "mcp__"

  fun is_mcp(name: String val): Bool =>
    name.at(prefix(), 0)

  fun bare(name: String val): String val =>
    """
    The MCP-side tool name: the exposed name without the prefix.
    """
    let out: String ref = String
    out.append(name.substring(prefix().size().isize()))
    out.clone()

  fun to_openai(tool: JSONObject val): (JSONObject val | None) =>
    """
    One entry of an MCP tools/list result as an OpenAI function schema.
    None when the entry carries no name. The MCP inputSchema is already
    JSON Schema, so it travels as the function's parameters unchanged.
    """
    let name: (String val | None) =
      try
        match tool("name")?
        | let s: String => s
        else
          None
        end
      end
    match name
    | let n: String val =>
      let desc: (String val | None) =
        try
          match tool("description")?
          | let s: String => s
          else
            None
          end
        end
      let params: (JSONObject val | None) =
        try
          match tool("inputSchema")?
          | let o: JSONObject => o
          else
            None
          end
        end
      var fn = JSONObject().update("name", prefix().add(n))
      match desc
      | let d: String val =>
        fn = fn.update("description", d)
      | None =>
        None
      end
      match params
      | let p: JSONObject val =>
        fn = fn.update("parameters", p)
      | None =>
        None
      end
      JSONObject.update("type", "function").update("function", fn)
    | None =>
      None
    end

  fun schemas(tools: JSONArray val): JSONArray val =>
    """
    A whole tools/list array translated to OpenAI schemas; entries
    without a name are skipped.
    """
    var out = JSONArray()
    for t in tools.values() do
      match t
      | let tool: JSONObject =>
        match to_openai(tool)
        | let schema: JSONObject val =>
          out = out.push(schema)
        | None =>
          None
        end
      end
    end
    out

  fun result_text(obj: JSONObject val): String val =>
    """
    The text of a tools/call result: every content item's text, joined
    with newlines. Empty results say so, so the model is never handed
    a blank message.
    """
    var out: String ref = String
    try
      match obj("result")?
      | let result: JSONObject =>
        match result("content")?
        | let items: JSONArray =>
          for item in items.values() do
            match item
            | let io: JSONObject =>
              try
                match io("text")?
                | let s: String =>
                  if out.size() > 0 then
                    out.push('\n')
                  end
                  out.append(s)
                end
              end
            end
          end
        end
      end
    end
    if out.size() == 0 then
      "(empty MCP result)"
    else
      out.clone()
    end

  fun error_message(obj: JSONObject val): (String val | None) =>
    """
    The message of a JSON-RPC error object, when the response carries
    one.
    """
    try
      match obj("error")?
      | let e: JSONObject =>
        try
          match e("message")?
          | let s: String =>
            return s
          end
        end
      end
    end
    None


class PendingCall
  """
  A tools/call in flight: who hears back when the response arrives.
  """
  let tc_id: String val
  let exposed: String val

  new create(tc_id': String val, exposed': String val) =>
    tc_id = tc_id'
    exposed = exposed'


class MCPProcessNotify is ProcessNotify
  """
  Forwards the server's stdio to the client actor.
  """
  let _client: MCPClient tag

  new iso create(client: MCPClient tag) =>
    _client = client

  fun ref stdout(process: ProcessMonitor ref, data: Array[U8] iso) =>
    _client.mcp_stdout(String.from_iso_array(consume data))

  fun ref stderr(process: ProcessMonitor ref, data: Array[U8] iso) =>
    // The server may log to stderr; it is not part of the protocol.
    None

  fun ref failed(process: ProcessMonitor ref, err: ProcessError) =>
    _client.mcp_process_failed(err.string())

  fun ref dispose(
    process: ProcessMonitor ref,
    status: ProcessExitStatus)
    =>
    _client.mcp_process_exited()


actor MCPClient
  """
  MCP client over stdio.

  Spawns the server process, runs the initialize handshake, lists the
  server's tools, and exposes them to the agent under the mcp__ prefix.
  Calls from the model become tools/call requests; responses are matched
  by JSON-RPC id and delivered through ToolNotify — the same channel the
  built-in ToolRunner uses.

  A server that fails to start or dies before the handshake completes
  tells the agent once via MCPStatusNotify; the agent continues with the
  built-in tools alone. When this process exits, the server sees EOF on
  its stdin and shuts down by itself.
  """
  let _auth: AmbientAuth
  let _exe: String val
  let _wd: String val
  let _env_vars: Array[String] val
  let _notify: ToolNotify tag
  let _status: MCPStatusNotify tag
  let _sp_auth: StartProcessAuth
  let _bp_auth: ApplyReleaseBackpressureAuth
  var _pm: (ProcessMonitor | None) = None
  var _buf: String ref = String
  var _next_id: I64 = 0
  // 0 = waiting for the initialize response, 1 = waiting for tools/list,
  // 2 = ready for calls.
  var _phase: USize = 0
  var _pending: Map[I64, PendingCall] = _pending.create()

  new create(
    auth: AmbientAuth,
    exe: String val,
    wd: String val,
    env_vars: Array[String] val,
    notify: ToolNotify tag,
    status: MCPStatusNotify tag)
    =>
    _auth = auth
    _exe = exe
    _wd = wd
    _env_vars = env_vars
    _notify = notify
    _status = status
    _sp_auth = StartProcessAuth(auth)
    _bp_auth = ApplyReleaseBackpressureAuth(auth)
    _spawn()

  fun ref _spawn() =>
    let path = FilePath(FileAuth(_auth), _exe)
    let no_args: Array[String] val = Array[String](0)
    let wd_path = FilePath(FileAuth(_auth), _wd)
    match StartProcess(
      _sp_auth,
      _bp_auth,
      MCPProcessNotify(this),
      path,
      no_args,
      _env_vars,
      wd_path)
    | let pm: ProcessMonitor =>
      _pm = pm
      _send_request("initialize", JSONObject())
    | let err: ProcessError =>
      _status.mcp_failed(
        ("could not start MCP server: ").add(err.string()))
    end

  /// Send a tools/call for one model tool call. The exposed name carries
  /// the mcp__ prefix; the server hears the bare name.
  be call(tc_id: String val, exposed: String val, arguments: String val) =>
    if _phase != 2 then
      _notify.tool_result(tc_id, exposed, "MCP server is not ready")
      return
    end
    let args: JSONObject val =
      match _parse_object(arguments)
      | let o: JSONObject val => o
      | None => JSONObject()
      end
    let params = JSONObject()
      .update("name", MCPTools.bare(exposed))
      .update("arguments", args)
    // Behaviors are serialized per actor, so the response (which arrives
    // via mcp_stdout) cannot be processed before the pending entry below
    // is in place.
    let id = _send_request("tools/call", params)
    _pending(id) = PendingCall(tc_id, exposed)

  fun ref _parse_object(text: String val): (JSONObject val | None) =>
    if text.size() == 0 then
      return JSONObject()
    end
    match JSONParser.parse(text)
    | let v: JSONValue =>
      match v
      | let obj: JSONObject =>
        return obj
      end
      None
    | let _: JSONParseError =>
      None
    end

  fun ref _send_request(
    method: String val,
    params: JSONObject val)
    : I64
    =>
    _next_id = _next_id + 1
    let req = JSONObject()
      .update("jsonrpc", "2.0")
      .update("id", _next_id)
      .update("method", method)
      .update("params", params)
    match _pm
    | let pm: ProcessMonitor =>
      pm.print(JSONPrinter.print(req))
    | None =>
      None
    end
    _next_id

  be mcp_stdout(data: String val) =>
    _buf.append(data)
    while true do
      let nl: (ISize | None) =
        try
          _buf.find("\n")?
        end
      match nl
      | let idx: ISize =>
        let line = String
        line.append(_buf.substring(0, idx))
        let line_val: String val = line.clone()
        _buf = _buf.substring(idx + 1)
        _handle_line(line_val)
      | None =>
        break
      end
    end

  fun ref _handle_line(line: String val) =>
    match JSONParser.parse(line)
    | let v: JSONValue =>
      match v
      | let obj: JSONObject =>
        _handle_response(obj)
      end
    | let _: JSONParseError =>
      // Not JSON-RPC; nothing to route.
      None
    end

  fun ref _handle_response(obj: JSONObject val) =>
    let req_id: (I64 | None) =
      try
        match obj("id")?
        | let i: I64 => i
        else
          None
        end
      end
    match req_id
    | None =>
      // A notification; this server sends none.
      None
    | let id: I64 =>
      if id == 1 then
        _handle_init_response(obj)
      elseif id == 2 then
        _handle_tools_response(obj)
      else
        _deliver_result(id, obj)
      end
    end

  fun ref _handle_init_response(obj: JSONObject val) =>
    match MCPTools.error_message(obj)
    | let msg: String val =>
      _status.mcp_failed(
        ("MCP server rejected initialize: ").add(msg))
    | None =>
      _phase = 1
      _send_request("tools/list", JSONObject())
    end

  fun ref _handle_tools_response(obj: JSONObject val) =>
    match MCPTools.error_message(obj)
    | let msg: String val =>
      _status.mcp_failed(("MCP tools/list failed: ").add(msg))
    | None =>
      let tools: (JSONArray val | None) =
        try
          match obj("result")?
          | let result: JSONObject =>
            match result("tools")?
            | let arr: JSONArray => arr
            else
              None
            end
          end
        end
      match tools
      | let arr: JSONArray val =>
        if arr.size() == 0 then
          _status.mcp_failed("MCP server exposes no tools")
        else
          _phase = 2
          _status.mcp_ready(MCPTools.schemas(arr))
        end
      | None =>
        _status.mcp_failed("MCP tools/list returned no usable tools")
      end
    end

  fun ref _deliver_result(req_id: I64, obj: JSONObject val) =>
    let pending_call: (PendingCall | None) =
      try
        _pending.remove(req_id)?._2
      end
    match pending_call
    | let pending: PendingCall =>
      let text: String val =
        match MCPTools.error_message(obj)
        | let msg: String val =>
          ("MCP error: ").add(msg)
        | None =>
          MCPTools.result_text(obj)
        end
      _notify.tool_result(pending.tc_id, pending.exposed, text)
    | None =>
      // A response to a call nobody tracks anymore.
      None
    end

  be mcp_process_exited() =>
    _fail_pending("MCP server exited")
    if _phase < 2 then
      _status.mcp_failed(
        "MCP server exited before the handshake completed")
    end

  be mcp_process_failed(err: String val) =>
    _fail_pending(("MCP server process failed: ").add(err))
    if _phase < 2 then
      _status.mcp_failed(("could not run MCP server: ").add(err))
    end

  fun ref _fail_pending(reason: String val) =>
    for pending in _pending.values() do
      _notify.tool_result(pending.tc_id, pending.exposed, reason)
    end
    _pending.clear()