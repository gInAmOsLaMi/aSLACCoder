use "term"
use "render"

actor Tui
  """
  Owns the screen: conversation view, input line, and terminal lifecycle.

  State lives here; rendering is delegated to the pure render package.
  Input arrives as decoded events from TuiInput, which ANSITerm owns.
  Main constructs the terminal and calls start() once every piece exists.
  """
  let _out: OutStream
  let _term_auth: TerminalAuth
  let _config: Config
  let _items: Array[RenderItem] = Array[RenderItem]
  let _input: InputLine = InputLine
  var _term: (ANSITerm tag | None) = None
  var _agent: (Agent tag | None) = None
  var _status: String = ""
  var _rows: USize = 24
  var _cols: USize = 80
  var _scroll: USize = 0
  // Workspace files the agent touched: (relative path, created).
  var _files: Array[(String val, Bool)] = Array[(String val, Bool)]
  var _streaming: Bool = false
  var _stream_text: String ref = String
  var _confirming: Bool = false
  var _confirm_name: String val = ""

  new create(
    out: OutStream,
    config: Config,
    term_auth: TerminalAuth)
    =>
    _out = out
    _term_auth = term_auth
    _config = config
    _welcome()
    _render()

  be start(term: ANSITerm tag, agent: Agent tag) =>
    _term = term
    _agent = agent

  // --- Agent updates ---

  be agent_delta(text: String iso) =>
    """
    Append a streaming chunk of the assistant's current turn.
    """
    if not _streaming then
      _streaming = true
      _stream_text = String
    end
    _stream_text.append(consume text)
    _render()

  be agent_done() =>
    """
    Finalize the assistant's current turn.
    """
    if _streaming then
      let finished = _stream_text = String
      _items.push(RenderItem("agent", ANSI.green(), finished.clone()))
      _streaming = false
    end
    _render()

  be set_status(text: String) =>
    _status = text
    _render()

  be show_error(text: String) =>
    _items.push(RenderItem("error", ANSI.red(), text.clone()))
    _scroll = 0
    _render()

  be restore_line(label: String val, text: String val) =>
    """
    One line of a resumed conversation, rendered like a live message.
    """
    let color =
      match label
      | "you" => ANSI.cyan()
      | "agent" => ANSI.green()
      else ANSI.grey()
      end
    _items.push(RenderItem(label, color, text))
    _scroll = 0
    _render()

  be note(text: String val) =>
    """
    A grey information line (session lifecycle).
    """
    _items.push(RenderItem("", ANSI.grey(), text))
    _render()

  be file_touched(path: String val, created: Bool) =>
    """
    The agent created or edited a workspace file; the right-hand panel
    shows it in folder structure. A path touched again keeps its place,
    marker updated.
    """
    var i: USize = 0
    var found = false
    while (i < _files.size()) and not found do
      try
        if _files(i)?._1 == path then
          _files(i)? = (path, created)
          found = true
        end
      end
      i = i + 1
    end
    if not found then
      _files.push((path, created))
    end
    _render()

  be show_confirmation(name: String val, detail: String val) =>
    """
    A mutating tool wants to run; ask the user before it does.
    """
    var preview: String ref = String
    preview.append(name)
    if detail.size() > 0 then
      preview.append(" -> ")
      preview.append(detail)
    end
    preview.append("\n[y] approve   [n] deny   [a] always")
    _items.push(RenderItem("confirm", ANSI.yellow(), preview.clone()))
    _confirm_name = name
    _confirming = true
    _scroll = 0
    _render()

  // --- Decoded input events (from TuiInput) ---

  be input_codepoint(cp: U32) =>
    if _confirming then
      // While a confirmation is pending, y/n/a decide and everything
      // else is ignored.
      match cp
      | 'y' | 'Y' =>
        _decide(true, false)
      | 'n' | 'N' =>
        _decide(false, false)
      | 'a' | 'A' =>
        _decide(true, true)
      else
        None
      end
      return
    end
    _input.insert(cp)
    _scroll = 0
    _render()

  fun ref _decide(approve: Bool, always: Bool) =>
    _confirming = false
    var record: String ref = String
    if approve then
      record.append("approved: ")
    else
      record.append("denied: ")
    end
    record.append(_confirm_name)
    _items.push(RenderItem("confirm", ANSI.grey(), record.clone()))
    match _agent
    | let a: Agent tag =>
      a.tool_decision(approve, always)
    end
    _render()

  be key_enter() =>
    let text = _input.submit()
    let stripped = text.clone()
    stripped.strip()
    if stripped.codepoints() > 0 then
      _items.push(RenderItem("you", ANSI.cyan(), text.clone()))
      _scroll = 0
      match _agent
      | let a: Agent tag =>
        a.user_input(text)
      end
    end
    _render()

  be key_backspace() =>
    _input.backspace()
    _render()

  be key_delete() =>
    _input.delete_forward()
    _render()

  be key_left() =>
    _input.move_left()
    _render()

  be key_right() =>
    _input.move_right()
    _render()

  be key_home() =>
    _input.move_home()
    _render()

  be key_end() =>
    _input.move_end()
    _render()

  be key_up() =>
    if _input.history_prev() then
      _render()
    end

  be key_down() =>
    if _input.history_next() then
      _render()
    end

  be key_page_up() =>
    _scroll = _scroll + _page_size()
    _render()

  be key_page_down() =>
    if _scroll > 0 then
      _scroll = _scroll - _page_size()
    end
    _render()

  be key_tab() =>
    // Completion arrives with the tools phase.
    None

  be key_escape() =>
    // Esc cancels the in-flight turn (or a pending confirmation).
    _confirming = false
    match _agent
    | let a: Agent tag =>
      a.cancel()
    end

  be resize(rows: U16, cols: U16) =>
    // A non-tty stdin can report 0x0 from a failed size query; keep the
    // current size in that case.
    if (rows >= 3) and (cols >= 8) then
      _rows = rows.usize()
      _cols = cols.usize()
      _render()
    end

  be stdin_closed() =>
    _quit()

  be request_quit() =>
    _quit()

  fun ref _page_size(): USize =>
    let h = if _rows > 2 then _rows - 2 else 1 end
    if h > 1 then h - 1 else 1 end

  fun ref _welcome() =>
    _items.push(
      RenderItem(
        "",
        ANSI.grey(),
        "aSLACCoder — type a message and press Enter. Up/Down browse history, PageUp/PageDown scroll, Esc cancels the current turn, Ctrl-C quits."))

  fun ref _render() =>
    let items =
      if _streaming then
        let all = Array[RenderItem](_items.size() + 1)
        for it in _items.values() do
          all.push(it)
        end
        all.push(RenderItem("agent", ANSI.green(), _stream_text.clone()))
        all
      else
        _items
      end

    _out.write(
      Render.screen_with_panel(
        items,
        _input.text(),
        _input.cursor(),
        _status,
        _scroll,
        _rows,
        _cols,
        "aSLACCoder · ".add(_config.model),
        Panel.lines(_files)))
    _out.flush()

  fun ref _quit() =>
    // Restore the terminal synchronously before @exit. ANSITerm's own
    // dispose is an actor message, and @exit never lets queued messages
    // run — relying on it left the terminal stuck in raw mode after
    // every quit.
    TerminalMode.restore(_term_auth)
    match _term
    | let t: ANSITerm tag => t.dispose()
    end
    Exit(0)


class _StdinFeed is InputNotify
  """
  Routes stdin chunks into the ANSI decoder and reports stdin EOF, so the
  TUI can restore the terminal before the process goes away.
  """
  let _term: ANSITerm tag
  let _tui: Tui tag

  new create(term: ANSITerm tag, tui: Tui tag) =>
    _term = term
    _tui = tui

  fun ref apply(data: Array[U8] iso) =>
    _term.apply(consume data)

  fun ref dispose() =>
    _tui.stdin_closed()
