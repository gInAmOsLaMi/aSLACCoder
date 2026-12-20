actor Agent
  """
  The conversation loop.

  Phase 1 is a mock echo so the TUI can be validated without an LLM.
  Phase 2 replaces the mock with the LLM client; the message interface
  (user_input, cancel) and the update path back to the Tui stay.
  """
  let _config: Config
  let _tui: Tui tag

  new create(config: Config, tui: Tui tag) =>
    _config = config
    _tui = tui

  be user_input(text: String) =>
    """
    Handle a submitted user line.
    """
    _tui.set_status("thinking...")
    var resp = recover String end
    resp.append("You said: \"")
    resp.append(text)
    resp.append("\"\n\n(Mock agent — the LLM client lands in phase 2.)\n")
    _tui.agent_delta(consume resp)
    _tui.agent_done()
    _tui.set_status("")

  be cancel() =>
    """
    Abort whatever is in flight.
    """
    _tui.agent_done()
    _tui.set_status("cancelled")
