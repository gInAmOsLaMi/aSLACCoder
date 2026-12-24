use "term"
use "render"
use "time"

actor Tui is LiveNotify
  """
  Owns the screen: conversation view, input line, and terminal lifecycle.

  State lives here; rendering is delegated to the pure render package.
  Input arrives as decoded events from TuiInput, which ANSITerm owns.
  Main constructs the terminal and calls start() once every piece exists.

  Two views on one screen, toggled with Tab: the fleet-ops dashboard
  (RIDERS / CI / WATCHDOGS / PARTNER QUEUE + budget strip, fed by the
  live probes) and the agent conversation. The dashboard renders through
  Deck.compose — the same panel renderer fleetdeck uses.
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

  // --- Dashboard view (fleet-ops panels) ---
  // Tab 0 = dashboard, 1 = agent. The dashboard is the default view: the
  // integrated app opens on the fleet deck, the agent is one Tab away.
  var _tab: USize = 0
  var _ascii: Bool = false
  var _riders: Array[String val] val =
    recover val
      let a = Array[String val]
      a.push("(loading roster...)")
      a
    end
  var _riders_meta: (String val | None) = None
  var _ci: Array[String val] val =
    recover val
      let a = Array[String val]
      a.push("(loading gh...)")
      a
    end
  var _watchdogs: Array[String val] val =
    recover val
      let a = Array[String val]
      a.push("(probing watchdogs...)")
      a
    end
  var _queue: Array[String val] val =
    recover val
      let a = Array[String val]
      a.push("(loading roster...)")
      a
    end
  var _budget_riders: String val = ""
  var _budget_disk: String val = ""
  var _budget_cmd: String val = ""
  var _dash_status: String = ""
  // Live probe references (for refetch on the refresh timer).
  var _ci_gh: (GhCi tag | None) = None
  var _disk: (DiskProbe tag | None) = None
  var _watchdogs_probe: (WatchdogsProbe tag | None) = None
  var _roster_probe: (RosterProbe tag | None) = None
  var _cmd_probe: (CmdProbe tag | None) = None
  var _timers: (Timers tag | None) = None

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
    // Tab toggles the two views: dashboard <-> agent conversation.
    _tab = (_tab + 1) % 2
    _render()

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
    if _tab == 0 then
      _render_dashboard()
    else
      _render_agent()
    end

  fun ref _render_agent() =>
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

  fun ref _render_dashboard() =>
    _out.write(
      Deck.compose(
        _dash_header(),
        _dash_panels(),
        _budget_strip(),
        _input.text(),
        _input.cursor(),
        _rows,
        _cols,
        _ascii))
    _out.flush()

  // --- Dashboard view: fleet-ops panels (fleetdeck's Deck renderer) ---

  fun ref _dash_panels(): Array[PanelContent] val =>
    recover val
      let a = Array[PanelContent]
      a.push(PanelContent(_dash_title("●", "RIDERS"), _riders_meta, _riders))
      a.push(PanelContent(_dash_title("◉", "CI"), None, _ci))
      a.push(PanelContent(_dash_title("◈", "WATCHDOGS"), None, _watchdogs))
      a.push(PanelContent(_dash_title("▤", "PARTNER QUEUE"), None, _queue))
      a
    end

  fun ref _dash_title(glyph: String val, name: String val): String val =>
    // Unicode glyphs mark the panels in normal mode; ASCII mode drops
    // them (they render as garbage boxes on brittle terminals).
    if _ascii then
      name.clone()
    else
      var t: String ref = String
      t.append(glyph)
      t.push(' ')
      t.append(name)
      t.clone()
    end

  fun ref _budget_strip(): String val =>
    // The segments the probes report (riders budget, disk, command
    // channel) joined; dot separators keep the strip ASCII.
    let parts = Array[String val]
    if _budget_riders.size() > 0 then
      parts.push(_budget_riders)
    end
    if _budget_disk.size() > 0 then
      parts.push(_budget_disk)
    end
    if _budget_cmd.size() > 0 then
      parts.push(_budget_cmd)
    end
    if parts.size() == 0 then
      return ""
    end
    var s = String
    var first = true
    for p in parts.values() do
      if not first then
        s.append(" . ")
      end
      s.append(p)
      first = false
    end
    s.clone()

  fun ref _dash_header(): Array[String val] val =>
    // The banner drops on short terminals; the info line stays.
    let banner: Array[String val] val =
      recover val
        let a = Array[String val]
        if (_rows >= 20) then
          a.push("  _   ____ _     _    ____  ____  ____")
          a.push(" / \\ / ___| |   / \\  / ___|/ ___|/ ___|")
          a.push("/ _ \\___ \\ |  / _ \\ | |   | |   \\___ \\")
        end
        a
      end
    var header = Array[String val]
    for b in banner.values() do
      header.push(b)
    end
    let sep: String val = if _ascii then "." else "·" end
    let left: String ref = String
    left.append("aslaccoder ")
    left.append(sep)
    left.append(" fleet ops ")
    left.append(sep)
    left.append(" debian13 ")
    left.append(sep)
    left.append(" owner: gInAmOsLaMi")
    let left_w = left.codepoints()
    let right: String val =
      if _dash_status.size() > 0 then
        _dash_status.clone()
      else
        var s = String
        s.append("live ")
        s.append(sep)
        s.append(" Tab for agent")
        s.clone()
      end
    var line: String ref = String
    line.append(left)
    if right.size() > 0 then
      let pad =
        if _cols > (left_w + right.codepoints() + 2) then
          _cols - left_w - right.codepoints() - 2
        else
          1
        end
      var p: USize = 0
      while p < pad do
        line.push(' ')
        p = p + 1
      end
      line.append(ANSI.grey())
      line.append(right)
      line.append(ANSI.reset())
    end
    header.push(line.clone())
    header.clone()

  // --- LiveNotify: the probes report panel data back ---

  be ci_update(lines: Array[String val] val) =>
    _ci = lines
    _render()

  be ci_error(msg: String val) =>
    let line = String
    line.append("gh: ")
    line.append(msg)
    _ci = recover val
      let a = Array[String val]
      a.push(line.clone())
      a
    end
    _render()

  be budget_update(line: String val) =>
    _budget_disk = line
    _render()

  be budget_error(msg: String val) =>
    _budget_disk = ("disk error: " + msg).clone()
    _render()

  be watchdogs_update(lines: Array[String val] val) =>
    _watchdogs = lines
    _render()

  be roster_update(
    riders: Array[String val] val,
    queue: Array[String val] val,
    meta: (String val | None),
    budget: String val)
    =>
    _riders = riders
    _queue = queue
    _riders_meta = meta
    _budget_riders = budget
    _render()

  be cmd_update(segment: String val) =>
    _budget_cmd = segment
    _render()

  // --- Probe sources + refresh timer ---

  be ci_source(gh: GhCi tag) =>
    _ci_gh = gh

  be disk_source(probe: DiskProbe tag) =>
    _disk = probe

  be watchdogs_source(probe: WatchdogsProbe tag) =>
    _watchdogs_probe = probe

  be roster_source(probe: RosterProbe tag) =>
    _roster_probe = probe

  be cmd_source(probe: CmdProbe tag) =>
    _cmd_probe = probe

  be timer_source(timers: Timers tag) =>
    _timers = timers

  be tick() =>
    // The refresh timer: periodic full refetch. Each panel keeps its
    // last good snapshot until its new one lands.
    _refresh_all()
    _render()

  fun ref _refresh_all() =>
    match _ci_gh
    | let gh: GhCi tag => gh.refetch()
    else
      None
    end
    match _disk
    | let probe: DiskProbe tag => probe.refetch()
    else
      None
    end
    match _watchdogs_probe
    | let probe: WatchdogsProbe tag => probe.refetch()
    else
      None
    end
    match _roster_probe
    | let probe: RosterProbe tag => probe.refetch()
    else
      None
    end
    match _cmd_probe
    | let probe: CmdProbe tag => probe.refetch()
    else
      None
    end

  fun ref _quit() =>
    // Teardown discipline: unsubscribe the refresh timer's asio event
    // first, then restore the terminal synchronously before @exit.
    match _timers
    | let t: Timers tag => t.dispose()
    end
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
