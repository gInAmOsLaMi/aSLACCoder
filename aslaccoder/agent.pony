use "llm"
use "net"

actor Agent is LlmNotify
  """
  The conversation loop: keeps the multi-turn history — append-only, so
  the server's prompt/KV cache keeps hitting on every turn — and drives
  one LLM turn at a time.

  Main constructs the LlmClient (it holds this actor's tag for the
  streaming callbacks) and hands it over with attach().
  """
  let _config: Config
  let _tui: Tui tag
  let _endpoint: LlmEndpoint val
  let _ambient: AmbientAuth
  let _history: Array[ChatMessage] = Array[ChatMessage]
  var _client: (LlmClient tag | None) = None
  var _busy: Bool = false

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
    _history.push(SystemMessage(AgentPrompts.system()))

  be attach(client: LlmClient tag) =>
    _client = client

  be user_input(text: String) =>
    """
    Handle a submitted user line.
    """
    if _busy then
      _tui.set_status("busy — wait for the current turn")
      return
    end
    match _client
    | let client: LlmClient tag =>
      _busy = true
      _tui.set_status("thinking...")
      _history.push(UserMessage(text))
      client.chat(_snapshot())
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
    if not _busy then
      return
    end
    _tui.agent_delta(consume text)

  be turn_complete(message: AssistantMessage val) =>
    if not _busy then
      return
    end
    _busy = false
    _history.push(message)
    _tui.agent_done()
    _tui.set_status("")

  be failed(err: LlmError) =>
    if not _busy then
      return
    end
    _busy = false
    _tui.agent_done()
    _tui.show_error(ErrorText(err))
    _tui.set_status("")

  be cancel() =>
    """
    Abort the in-flight turn.
    """
    if not _busy then
      return
    end
    _busy = false
    match _client
    | let client: LlmClient tag =>
      client.cancel()
    end
    _tui.agent_done()
    _tui.set_status("cancelled")


primitive AgentPrompts
  """
  The default system prompt. A --system-prompt flag lands with the tools
  phase.
  """
  fun system(): String val =>
    "You are a helpful coding assistant. Answer clearly and concisely."
