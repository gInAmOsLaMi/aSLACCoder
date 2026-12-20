use "http_client"
use "json"
use "net"

// ---- endpoint ----

class val LlmEndpoint
  """
  A parsed OpenAI-compatible base URL: where to connect and the API path
  prefix. The client appends `/chat/completions` to the prefix.
  """
  let host: String val
  let port: String val
  let path: String val
  let https: Bool

  new val create(
    host': String val,
    port': String val,
    path': String val,
    https': Bool)
    =>
    host = host'
    port = port'
    path = path'
    https = https'


primitive EndpointParser
  """
  Parse an OpenAI-compatible base URL into an endpoint.

  Accepts `http://host[:port][/path]` and the https equivalent. Anything
  else is rejected with a message suitable for the user.
  """
  fun parse(url: String val): (LlmEndpoint val | String val) =>
    var i: USize = 0
    var https = false
    if _has_prefix(url, "http://") then
      i = 7
    elseif _has_prefix(url, "https://") then
      https = true
      i = 8
    else
      return "base-url must start with http:// or https://"
    end

    // The authority runs to the next '/' or the end of the string.
    var auth_end = i
    while (auth_end < url.size()) and (_byte_at(url, auth_end) != 0x2F) do
      auth_end = auth_end + 1
    end

    var authority: String ref = url.substring(i.isize(), auth_end.isize())
    authority.strip()

    var host_text: String val = ""
    var port_text: String val = if https then "443" else "80" end
    var colon: (ISize | None) = None
    try
      colon = authority.find(":")?
    end

    match colon
    | let c: ISize =>
      host_text = authority.substring(0, c)
      port_text = authority.substring(c + 1, authority.size().isize())
      if not _all_digits(port_text) then
        return "invalid port in base-url"
      end
    | None =>
      host_text = authority.clone()
    end

    if host_text.size() == 0 then
      return "base-url has no host"
    end

    var path_text: String ref =
      url.substring(auth_end.isize(), url.size().isize())
    path_text.strip()
    // Strip one trailing slash so prefix + "/chat/completions" stays clean.
    if (path_text.size() > 0)
      and (_byte_at(path_text, path_text.size() - 1) == 0x2F)
    then
      path_text = path_text.substring(0, (path_text.size() - 1).isize())
    end

    LlmEndpoint(host_text, port_text, path_text.clone(), https)

  fun _has_prefix(s: String box, prefix: String box): Bool =>
    try
      s.find(prefix)? == 0
    else
      false
    end

  fun _byte_at(s: String box, i: USize): U8 =>
    try
      s(i)?
    else
      0
    end

  fun _all_digits(s: String box): Bool =>
    if s.size() == 0 then
      return false
    end
    for b in s.values() do
      if (b < 0x30) or (b > 0x39) then
        return false
      end
    end
    true


// ---- errors ----

class val LlmConnectionFailed
  let reason: ConnectionFailureReason

  new val create(reason': ConnectionFailureReason) =>
    reason = reason'


class val LlmHttpStatus
  """
  The server answered with a non-2xx status; body carries the server's
  error message when it sent one.
  """
  let status: U16
  let body: String val

  new val create(status': U16, body': String val) =>
    status = status'
    body = body'


primitive LlmParseFailed
primitive LlmStreamClosed
primitive LlmCancelled

type LlmError is
  ( LlmConnectionFailed
  | LlmHttpStatus
  | LlmParseFailed
  | LlmStreamClosed
  | LlmCancelled )


primitive ErrorText
  """
  A user-facing description of an LLM error.
  """
  fun apply(err: LlmError): String iso^ =>
    match err
    | let e: LlmConnectionFailed =>
      var s = recover String end
      s.append("connection failed: ")
      s.append(_reason_text(e.reason))
      s
    | let e: LlmHttpStatus =>
      var s = recover String end
      s.append("server returned HTTP ")
      s.append(e.status.string())
      if e.body.size() > 0 then
        s.append(": ")
        s.append(e.body)
      end
      s
    | LlmParseFailed =>
      _msg("malformed response from the server")
    | LlmStreamClosed =>
      _msg("the connection closed before the turn finished")
    | LlmCancelled =>
      _msg("cancelled")
    end

  fun _msg(text: String box): String iso^ =>
    var s: String ref = String
    s.append(text)
    s.clone()

  fun _reason_text(reason: ConnectionFailureReason): String iso^ =>
    match reason
    | ConnectionFailedDNS =>
      _msg("could not resolve the host")
    | ConnectionFailedTCP =>
      _msg("could not connect")
    | ConnectionFailedSSL =>
      _msg("TLS handshake failed")
    | ConnectionFailedTimeout =>
      _msg("connection timed out")
    | ConnectionFailedTimerError =>
      _msg("connection timer error")
    end


// ---- streaming notify ----

interface LlmNotify
  """
  Streaming updates from an LlmClient, delivered to whoever started the
  turn.
  """
  be delta(text: String iso)
    """
    A chunk of the assistant's reply, as it is generated.
    """
  be turn_complete(message: AssistantMessage val)
    """
    The turn finished; the message carries the full reply.
    """
  be failed(err: LlmError)
    """
    The turn could not be completed.
    """


// ---- client ----

actor LlmClient is HTTPClientConnectionActor
  """
  One chat turn per client. Connects on construction, sends the request
  when ready, and streams deltas to the notify. The connection is kept
  alive for the next turn; a stale connection is rebuilt transparently.
  """
  let _notify: LlmNotify tag
  let _auth: TCPConnectAuth
  // The TLS trust configuration for https base URLs, built by Main: the
  // system trust store, or a --ca-bundle file when given. Unused for http.
  let _ssl_ctx: SSLContext val
  let _host: String val
  let _port: String val
  let _path: String val
  let _model: String val
  let _api_key: (String val | None)
  let _https: Bool
  var _http: HTTPClientConnection = HTTPClientConnection.none()
  var _ready: Bool = false
  var _dead: Bool = false
  var _pending: (HTTPRequest val | None) = None
  var _streaming: Bool = false
  var _error_mode: Bool = false
  var _error_status: U16 = 0
  var _error_body: String ref = String
  var _parser: (SseStreamParser | None) = None
  var _sent_len: USize = 0
  var _cancelled: Bool = false

  new create(
    auth: TCPConnectAuth,
    ssl_ctx: SSLContext val,
    notify: LlmNotify tag,
    endpoint: LlmEndpoint val,
    model: String val,
    api_key: (String val | None))
    =>
    _notify = notify
    _auth = auth
    _ssl_ctx = ssl_ctx
    _host = endpoint.host
    _port = endpoint.port
    _path = endpoint.path
    _model = model
    _api_key = api_key
    _https = endpoint.https
    _connect()

  fun ref _http_client_connection(): HTTPClientConnection =>
    _http

  fun ref _connect() =>
    if _https then
      _http =
        HTTPClientConnection.ssl(
          _auth,
          _ssl_ctx,
          _host,
          _port,
          this,
          ClientConnectionConfig)
    else
      _http =
        HTTPClientConnection(_auth, _host, _port, this, ClientConnectionConfig)
    end
    _ready = false
    _dead = false

  be chat(messages: Array[ChatMessage] val, tools: JSONArray val) =>
    """
    Run one streaming turn over the given conversation history, offering
    the given OpenAI tool schemas to the model.
    """
    if _streaming then
      return
    end
    _cancelled = false
    _sent_len = 0
    _error_mode = false
    _error_status = 0
    _error_body = String
    _parser = None

    let body: String val =
      Serialize.request_body(_model, messages, tools)
    var opts = Request.post(_path.add("/chat/completions"))
      .header("Accept", "text/event-stream")
    match _api_key
    | let k: String val =>
      opts = opts.bearer_auth(k)
    end
    let req = opts.json_body(body).build()

    if _dead then
      _connect()
      _pending = req
    elseif _ready then
      _send(req)
    else
      _pending = req
    end

  fun ref _send(req: HTTPRequest val) =>
    match _http.send_request(req)
    | SendRequestOK =>
      None
    | ConnectionClosed =>
      // Stale keep-alive connection: rebuild and retry once.
      _connect()
      _pending = req
    | ResponsePending =>
      _notify.failed(LlmStreamClosed)
    end

  fun ref on_connected() =>
    _ready = true
    match _pending
    | let req: HTTPRequest val =>
      _pending = None
      _send(req)
    end

  fun ref on_response(response: Response val) =>
    if (response.status >= 200) and (response.status < 300) then
      _streaming = true
      _parser = SseStreamParser
      _sent_len = 0
    else
      _error_mode = true
      _error_status = response.status
    end

  fun ref on_body_chunk(data: Array[U8] val) =>
    if _error_mode then
      _error_body.append(data)
    else
      match _parser
      | let p: SseStreamParser =>
        p.feed(data)
        _emit_new_content(p)
      end
    end

  fun ref _emit_new_content(p: SseStreamParser) =>
    let total = p.content_size()
    if total > _sent_len then
      let tail = p.content().substring(
        _sent_len.isize(),
        total.isize())
      _sent_len = total
      _notify.delta(consume tail)
    end

  fun ref on_response_complete() =>
    if _error_mode then
      let body_text: String val = _error_body.clone()
      _notify.failed(LlmHttpStatus(_error_status, body_text))
    else
      match _parser
      | let p: SseStreamParser =>
        _notify.turn_complete(
          AssistantMessage(p.build_content(), p.build_tool_calls()))
      | None =>
        _notify.failed(LlmParseFailed)
      end
    end
    _streaming = false
    _parser = None

  fun ref on_connection_failure(reason: ConnectionFailureReason) =>
    _ready = false
    _dead = true
    _notify.failed(LlmConnectionFailed(reason))

  fun ref on_parse_error(err: ParseError) =>
    // The HTTP layer could not parse the response; the detail adds
    // nothing the user can act on.
    None
    _notify.failed(LlmParseFailed)

  fun ref on_closed() =>
    if _streaming and not _cancelled then
      _notify.failed(LlmStreamClosed)
    end
    _streaming = false
    _ready = false
    // The connection is gone; the next turn rebuilds it.
    _dead = true

  be cancel() =>
    """
    Abort the in-flight turn.
    """
    if _streaming then
      _cancelled = true
      _http.close()
    end
