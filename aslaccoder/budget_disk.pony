use "backpressure"
use "files"
use "process"

class DiskRunner is ProcessNotify
  """
  Collects one `df -Pk /` invocation's stdout and hands it (or the
  error) back to the probing actor.
  """
  let _probe: DiskProbe tag
  var _stdout: String ref = String
  var _done: Bool = false

  new create(probe: DiskProbe tag) =>
    _probe = probe

  fun ref stdout(process: ProcessMonitor ref, data: Array[U8] iso) =>
    _stdout.append(String.from_iso_array(consume data))

  fun ref stderr(process: ProcessMonitor ref, data: Array[U8] iso) =>
    // df's diagnostics are not panel data.
    None

  fun ref failed(process: ProcessMonitor ref, err: ProcessError) =>
    if not _done then
      _done = true
      _probe.df_failed(err.string())
    end

  fun ref dispose(
    process: ProcessMonitor ref,
    status: ProcessExitStatus)
    =>
    if not _done then
      _done = true
      _probe.df_done(_stdout.clone())
    end


actor DiskProbe
  """
  Probes the root filesystem's disk usage via `df -Pk /` and reports one
  budget-strip segment: bar + capacity percent + free space. Probed at
  startup and re-probed on refresh; the tokens and actions segments of
  the budget strip stay static until M3 brings the orchestrator's
  budget data.
  """
  let _auth: AmbientAuth
  let _sp_auth: StartProcessAuth
  let _bp_auth: ApplyReleaseBackpressureAuth
  let _notify: LiveNotify tag
  let _vars: Array[String] val
  var _running: Bool = false

  new create(
    auth: AmbientAuth,
    notify: LiveNotify tag,
    vars: Array[String] val)
    =>
    _auth = auth
    _sp_auth = StartProcessAuth(auth)
    _bp_auth = ApplyReleaseBackpressureAuth(auth)
    _notify = notify
    _vars = vars
    _probe()

  fun ref _probe() =>
    if _running then
      return
    end
    _running = true
    let df = FilePath(FileAuth(_auth), "/usr/bin/df")
    // argv[0] is the binary name — StartProcess passes args as argv.
    let args = Array[String](3)
    args.push("df")
    args.push("-Pk")
    args.push("/")
    // StartProcess wants a ProcessNotify iso; hoist self to tag so the
    // constructor call infers iso, not ref^.
    let probe_tag: DiskProbe tag = this
    let notifier: ProcessNotify iso = DiskRunner(probe_tag)
    match StartProcess(
      _sp_auth,
      _bp_auth,
      consume notifier,
      df,
      args.clone(),
      _vars,
      None)
    | let pm: ProcessMonitor =>
      pm.done_writing()
    | let err: ProcessError =>
      df_failed(err.string())
    end

  be df_done(stdout: String val) =>
    _running = false
    match _budget_line(stdout)
    | let line: String val => _notify.budget_update(line)
    | None => _notify.budget_error("df output unparseable")
    end

  be df_failed(err: String val) =>
    _running = false
    _notify.budget_error(err)

  be refetch() =>
    // Refresh re-probes; an in-flight probe is already fresh.
    _probe()

  fun _budget_line(stdout: String val): (String val | None) =>
    """
    The `df -Pk /` data line into "disk [bar] NN%  XG free". None when
    the output doesn't have the expected shape.
    """
    var line_start: USize = 0
    var i: USize = 0
    var done = false
    while not done do
      if i >= stdout.size() then
        match _data_line(stdout, line_start)
        | let l: String val =>
          return l
        end
        done = true
      else
        if _byte(stdout, i) == 0x0A then
          match _data_line(stdout, line_start)
          | let l: String val =>
            return l
          end
          line_start = i + 1
        end
        i = i + 1
      end
    end
    None

  fun _data_line(
    content: String box,
    start: USize)
    : (String val | None)
    =>
    """
    Parse one df line: six fields, the last one "/" (the mount point).
    """
    var pos: USize = start
    // Skip whitespace-separated fields; collect the 5th (capacity) and
    // 3rd (available) plus verify the 6th is "/".
    var field: USize = 0
    var capacity: USize = 0
    var avail: USize = 0
    var mounted = false
    var field_done = false
    let n = content.size()
    while (pos < n) and (not field_done) do
      // Skip leading spaces.
      while (pos < n) and (_byte(content, pos) == 0x20) do
        pos = pos + 1
      end
      if pos >= n then
        field_done = true
      else
        let fstart = pos
        // A field ends at a space, a newline, or the end of content.
        while (pos < n)
          and (_byte(content, pos) != 0x20)
          and (_byte(content, pos) != 0x0A)
        do
          pos = pos + 1
        end
        field = field + 1
        if field == 4 then
          // Column 4 of df -P is Available (3 is Used).
          avail = _number(content, fstart, pos - fstart)
        elseif field == 5 then
          capacity = _number(content, fstart, pos - fstart)
        elseif field == 6 then
          // The mount field must be exactly "/".
          mounted = ((pos - fstart) == 1) and (_byte(content, fstart) == 0x2F)
          field_done = true
        end
        if (field >= 6) and (not mounted) then
          field_done = true
        end
      end
    end
    if not mounted or (capacity > 100) then
      return None
    end
    let free_g = (avail + 524288) / 1048576
    let line = String
    line.append("disk ")
    line.append(_bar(capacity))
    line.push(' ')
    line.append(capacity.string())
    line.push('%')
    line.append("  ")
    line.append(free_g.string())
    line.append("G free")
    line.clone()

  fun _bar(pct: USize): String val =>
    // Ten cells, filled by capacity percent (rounded).
    var filled = (pct + 5) / 10
    if filled > 10 then
      filled = 10
    end
    var s = String
    s.push('[')
    var i: USize = 0
    while i < 10 do
      if i < filled then
        s.push('#')
      else
        s.push('-')
      end
      i = i + 1
    end
    s.push(']')
    s.clone()

  fun _number(content: String box, start: USize, len: USize): USize =>
    // Digits only; a trailing '%' (capacity field) is ignored.
    var value: USize = 0
    var i: USize = 0
    while i < len do
      let b = _byte(content, start + i)
      if (b >= 0x30) and (b <= 0x39) then
        value = (value * 10) + (b.usize() - 0x30)
      end
      i = i + 1
    end
    value

  fun _byte(s: String box, i: USize): U8 =>
    try
      s(i)?
    else
      0
    end