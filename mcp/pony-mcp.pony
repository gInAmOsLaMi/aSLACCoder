use "collections"
use "files"
use "json"
use "time"

type ReqId is (I64 | String | None)

class \nodoc\ val CacheEntry
  """
  A delivered fetch text with its expiry (wall-clock seconds).
  """
  let text: String val
  let expires: U64

  new val create(text': String val, expires': U64) =>
    text = text'
    expires = expires'

actor PonyWebMCP
  """
  The main MCP server actor handling JSON-RPC requests.
  """
  let _env: Env
  let _gh_token: (String val | None)
  var _cache: Map[String val, CacheEntry val] = _cache.create()

  new create(env: Env) =>
    _env = env
    _gh_token = _read_gh_token(env)

  be handle_line(line: String) =>
  """
  Handles an incoming JSON-RPC request line from stdin.
  """
    let trimmed = line.clone()
    trimmed.strip()
    if trimmed.size() == 0 then return end

    try
      let obj =
        match JSONParser.parse(trimmed.clone())
        | let o: JSONObject => o
        else error end
      let method = obj("method")? as String
      let id_val: ReqId =
        try
          obj("id")? as I64
        else
          try obj("id")? as String else None end
        end

      // Ignore JSON-RPC notifications (e.g., notifications/initialized)
      match id_val
      | None =>
        if method.at("notifications/", 0) then
          return
        end
      end

      match method
      | "server/discover" =>
        _send_response(id_val, _make_initialize_response("2026-07-28"))
      | "initialize" =>
        _send_response(id_val, _make_initialize_response("2025-11-25"))
      | "tools/list" =>
        _send_response(id_val, _make_tools_list_response())
      | "tools/call" =>
        let params = obj("params")? as JSONObject
        let tool_name = params("name")? as String
        let args = params("arguments")? as JSONObject
        match tool_name
        | "fetch" => _handle_fetch(id_val, args)?
        | "browser_fetch" => _handle_browser_fetch(id_val, args)?
        | "gh_thread" => _handle_gh_thread(id_val, args)
        else _send_error(id_val, -32601, "Method not found: " + tool_name)
        end
      else _send_error(id_val, -32601, "Method not found: " + method)
      end
    else
      _send_error(None, -32700, "Parse error")
    end

  be deliver_fetch_result(
    id_val: ReqId,
    url: String val,
    body: String val,
    offset: USize = 0,
    limit: USize = 15_000,
    format: String val = "markdown")
  =>
  """
  Delivers fetch results to the client with title and rendered content
  (markdown by default; text mode keeps the old tag-stripping output),
  caching the delivered text briefly so repeat reads cost nothing.
  """
    let title = HTMLCleaner.extract_title(body.clone())
    (let cleaned, let total, let has_more) =
      if format == "markdown" then
        let full = MDRenderer.render(body)
        let full_size = full.size()
        if offset >= full_size then
          ("", full_size, false)
        else
          let end_pos = (offset + limit).min(full_size)
          let slice: String val = full.substring(offset.isize(),
            end_pos.isize())
          let shown: String val =
            if end_pos < full_size then slice + "..." else slice end
          (shown, full_size, end_pos < full_size)
        end
      else
        HTMLCleaner.strip_html_chunk(consume body, offset, limit)
      end
    let header =
      if title.size() > 0 then
        "Title: " + title + "\nTotal-Chars: " + total.string() +
        "\nHas-More: " + has_more.string() + "\n\n"
      else
        ""
      end
    let text: String val = header + cleaned
    if _cache.size() > 48 then _cache.clear() end
    let five_min: U64 = Time.millis() + 300_000
    _cache.update(_cache_key(url, offset, limit, format),
      CacheEntry(text, five_min))
    let text_item = JSONObject
      .update("type", "text")
      .update("text", text)
    let result = JSONObject.update("content", JSONArray.push(text_item))
    _send_response(id_val, result)

  be deliver_fetch_error(id_val: ReqId, code: I32) =>
    _send_error(id_val, -32603, "Fetch failed with exit code: " + code.string())

  be deliver_fetch_http_error(id_val: ReqId, http: I64, detail: String val) =>
    _send_error(
      id_val,
      -32603,
      "HTTP " + http.string() + " -- " + detail)

  be deliver_gh_digest(id_val: ReqId, raw: String val) =>
    _send_result_text(id_val, GhDigest.digest(consume raw))

  fun _get_usize_arg(args: JSONObject, key: String, default: USize): USize =>
    try
      match args(key)?
      | let i: I64 => if i >= 0 then i.usize() else default end
      else default
      end
    else default
    end

  fun _make_initialize_response(version: String): JSONObject =>
    let capabilities = JSONObject.update("tools", JSONObject)
    let server_info = JSONObject
      .update("name", "PonyWebMCP")
      .update("version", "0.11.0")
    JSONObject
      .update("protocolVersion", version)
      .update("capabilities", capabilities)
      .update("serverInfo", server_info)

  fun _make_tools_list_response(): JSONObject =>
    let url_prop = JSONObject
      .update("type", "string")
      .update("description", "URL to fetch")
    let offset_prop = JSONObject
      .update("type", "integer")
      .update("description", "Character offset for pagination")
      .update("default", I64(0))
    let limit_prop = JSONObject
      .update("type", "integer")
      .update("description", "Maximum characters to return")
      .update("default", I64(15000))
    let format_prop = JSONObject
      .update("type", "string")
      .update("description",
        "Render mode: markdown (default, structure preserved) or text " +
          "(tags stripped to plain text)")
      .update("enum", JSONArray.push("markdown").push("text"))

    let props = JSONObject
      .update("url", url_prop)
      .update("offset", offset_prop)
      .update("limit", limit_prop)
      .update("format", format_prop)
    let input_schema = JSONObject
      .update("type", "object")
      .update("properties", props)
      .update("required", JSONArray.push("url"))

    let fetch_tool = JSONObject
      .update("name", "fetch")
      .update("description", "Fetch web page via curl, return cleaned text; HTTP 4xx/5xx surface as errors; api.github.com uses your token when available")
      .update("inputSchema", input_schema)

    let browser_tool = JSONObject
      .update("name", "browser_fetch")
      .update("description", "Render page using headless Chromium")
      .update("inputSchema", input_schema)

    let gh_props = JSONObject
      .update("owner",
        JSONObject.update("type", "string")
          .update("description", "GitHub repo owner"))
      .update("repo",
        JSONObject.update("type", "string")
          .update("description", "GitHub repo name"))
      .update("number",
        JSONObject.update("type", "integer")
          .update("description", "Issue or pull request number"))
    let gh_schema = JSONObject
      .update("type", "object")
      .update("properties", gh_props)
      .update("required",
        JSONArray.push("owner").push("repo").push("number"))
    let gh_tool = JSONObject
      .update("name", "gh_thread")
      .update("description",
        "GitHub thread digest: state, labels, comments, last comment " +
          "author, review states (api.github.com, authenticated)")
      .update("inputSchema", gh_schema)

    let tools = JSONArray
      .push(fetch_tool)
      .push(browser_tool)
      .push(gh_tool)
    JSONObject.update("tools", tools)

  fun ref _handle_fetch(id_val: ReqId, args: JSONObject) ? =>
    let url = args("url")? as String
    if not (url.at("http://", 0) or url.at("https://", 0)) then
      _send_error(
        id_val,
        -32602,
        "Invalid URL: must start with http:// or https://")
      return
    end
    let offset = _get_usize_arg(args, "offset", 0)
    let limit = _get_usize_arg(args, "limit", 15_000)
    let format = _get_str_arg(args, "format", "markdown")
    let key = _cache_key(url, offset, limit, format)
    let now = Time.millis()
    if _cache.contains(key) then
      try
        let hit = _cache(key)?
        if hit.expires > now then
          _send_result_text(id_val, hit.text)
          return
        end
      end
      _cache.remove(key)?
    end
    let auth: (String val | None) =
      if url.at("https://api.github.com/", 0) then _gh_token else None end
    let kind = FetchPage(url, offset, limit, auth, format)
    if not CurlRunner.run(_get_auth(), this, id_val, kind) then
      _send_error(id_val, -32603, "Failed to start curl process")
    end

  fun tag _cache_key(
    url: String val,
    offset: USize,
    limit: USize,
    format: String val): String val =>
    let k: String val = recover val
      url + "\t" + offset.string() + "\t" + limit.string() + "\t" +
        format
    end
    k

  fun _handle_gh_thread(id_val: ReqId, args: JSONObject) =>
    """
    One-call GitHub thread digest: issue state, labels, comment count,
    last comment author, PR reviews. Needs the token (API-only tool).
    """
    let owner = _get_str_arg(args, "owner", "")
    let repo = _get_str_arg(args, "repo", "")
    let number = _get_i64_arg(args, "number")
    if (owner.size() == 0) or (repo.size() == 0) or (number == 0) then
      _send_error(id_val, -32602,
        "gh_thread needs owner, repo, and number")
      return
    end
    match _gh_token
    | let tok: String val =>
      let kind = GhDigestPage(owner, repo, number, tok)
      if not GhDigestRunner.run(_get_auth(), this, id_val, kind) then
        _send_error(id_val, -32603, "Failed to start curl process")
      end
    | None =>
      _send_error(id_val, -32603,
        "no GitHub token (set GITHUB_TOKEN or ~/.git-credentials)")
    end

  fun tag _get_i64_arg(args: JSONObject, key: String): I64 =>
    try
      match args(key)?
      | let i: I64 => i
      else 0
      end
    else 0
    end

  fun tag _get_str_arg(
    args: JSONObject,
    key: String,
    default: String val): String val =>
    try
      match args(key)?
      | let s: String => s
      else default
      end
    else default
    end

  fun _send_result_text(id_val: ReqId, text: String val) =>
    let text_item = JSONObject
      .update("type", "text")
      .update("text", text)
    _send_response(id_val,
      JSONObject.update("content", JSONArray.push(text_item)))

  fun tag _env_var(env: Env, key: String val): String val =>
    """
    Lookup in env.vars (KEY=VALUE strings); empty when absent.
    """
    let prefix: String val = recover val key + "=" end
    for kv in env.vars.values() do
      if kv.at(prefix, 0) then
        let cut: String val = kv.substring(prefix.size().isize())
        return cut
      end
    end
    ""

  fun tag _read_gh_token(env: Env): (String val | None) =>
    """
    GITHUB_TOKEN first; else the github.com line of ~/.git-credentials,
    the text between ':' and the last '@'. None when neither is found.
    """
    let tok = _env_var(env, "GITHUB_TOKEN").trim()
    if tok.size() > 0 then return tok end
    let home = _env_var(env, "HOME")
    if home.size() == 0 then return None end
    let cred = FilePath(FileAuth(env.root), home + "/.git-credentials")
    let f = File(cred)
    for line in f.lines() do
      if line.at("https://", 0) and line.contains("github.com") then
        try
          let at = line.rfind("@")?
          let head = line.substring(8, at)
          let colon = head.find(":")?
          let cut: String val = line.substring(colon + 9, at)
          return cut
        end
      end
    end
    None

  fun _handle_browser_fetch(id_val: ReqId, args: JSONObject) ? =>
    let url = args("url")? as String
    if not (url.at("http://", 0) or url.at("https://", 0)) then
      _send_error(
        id_val,
        -32602,
        "Invalid URL: must start with http:// or https://")
      return
    end
    let offset = _get_usize_arg(args, "offset", 0)
    let limit = _get_usize_arg(args, "limit", 15_000)
    let format = _get_str_arg(args, "format", "markdown")
    let kind = ChromiumFetchPage(url, offset, limit, format)
    if not ChromiumRunner.run(_get_auth(), this, id_val, kind) then
      _send_error(id_val, -32603, "Failed to start Chromium process")
    end

  fun _send_response(id_val: ReqId, result: JSONObject) =>
    let response = JSONObject
      .update("jsonrpc", "2.0")
      .update("id", _id_to_json(id_val))
      .update("result", result)
    _env.out.print(JSONPrinter.print(response))

  fun _send_error(id_val: ReqId, code: I32, message: String) =>
    let error_obj = JSONObject
      .update("code", code.i64())
      .update("message", message)
    let response = JSONObject
      .update("jsonrpc", "2.0")
      .update("id", _id_to_json(id_val))
      .update("error", error_obj)
    _env.out.print(JSONPrinter.print(response))

  fun _id_to_json(id_val: ReqId): JSONValue =>
    match \exhaustive\ id_val
    | let i: I64 => i
    | let s: String => s
    | None => None
    end

  fun _get_auth(): AmbientAuth => _env.root

