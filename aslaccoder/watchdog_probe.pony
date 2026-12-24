use "backpressure"
use "files"
use "process"
use "render"
use "time"

class PgrepRunner is ProcessNotify
  """
  Collects one pgrep invocation's stdout (PID lines) and hands it (or
  the error) back to the probing actor.
  """
  let _probe: WatchdogsProbe tag
  let _which: String val
  var _stdout: String ref = String
  var _done: Bool = false

  new create(probe: WatchdogsProbe tag, which: String val) =>
    _probe = probe
    _which = which

  fun ref stdout(process: ProcessMonitor ref, data: Array[U8] iso) =>
    _stdout.append(String.from_iso_array(consume data))

  fun ref stderr(process: ProcessMonitor ref, data: Array[U8] iso) =>
    // pgrep's diagnostics are not panel data.
    None

  fun ref failed(process: ProcessMonitor ref, err: ProcessError) =>
    if not _done then
      _done = true
      _probe.pgrep_done(_which, "")
    end

  fun ref dispose(
    process: ProcessMonitor ref,
    status: ProcessExitStatus)
    =>
    if not _done then
      _done = true
      _probe.pgrep_done(_which, _stdout.clone())
    end


actor WatchdogsProbe
  """
  The WATCHDOGS panel's data source (contract v1): reads the fleet's
  state files (sentinel log/state, github-watch tsv/log) and asks pgrep
  for daemon liveness — existence truth — then composes the panel
  lines:

    sentinel UP (pid 92988) last 12m
             handled 18
    gh-watch UP (pid 92991) last 16:56:56
             6 threads

  Sweep-age needs a date, which sentinel.log carries; watch.log is
  clock-only, so gh-watch shows its absolute last-check time. pgrep
  patterns are the contract's, and PIDs are never cached — they are
  derived fresh on every probe (the old cached PIDs died in the sdb1
  incident).
  """
  let _auth: AmbientAuth
  let _sp_auth: StartProcessAuth
  let _bp_auth: ApplyReleaseBackpressureAuth
  let _notify: LiveNotify tag
  let _home: String val
  var _running: Bool = false
  var _stage: USize = 0
  // file-derived state
  var _sent_ts: (I64 | None) = None
  var _handled: (USize | None) = None
  var _threads: (USize | None) = None
  var _watch_clock: String val = ""
  // pgrep results (empty = no match = DOWN)
  var _sent_pid: String val = ""
  var _watch_pid: String val = ""

  new create(
    auth: AmbientAuth,
    notify: LiveNotify tag,
    home: String val)
    =>
    _auth = auth
    _sp_auth = StartProcessAuth(auth)
    _bp_auth = ApplyReleaseBackpressureAuth(auth)
    _notify = notify
    _home = home
    _running = true
    _read_files()
    _pgrep_stage()

  be refetch() =>
    // Refresh re-probes; an in-flight probe is already fresh.
    if _running then
      return
    end
    _running = true
    _stage = 0
    _sent_ts = None
    _handled = None
    _threads = None
    _watch_clock = ""
    _sent_pid = ""
    _watch_pid = ""
    _read_files()
    _pgrep_stage()

  fun ref _read_files() =>
    let base = String
    base.append(_home)
    base.append("/.local/share")
    let base_val: String val = base.clone()

    match LiveFleet.read_file(
      _auth, base_val.add("/fleet-sentinel/sentinel.log"))
    | let log: String val =>
      let ts = LiveFleet.latest_log_timestamp(log)
      if ts.size() > 0 then
        _sent_ts = Civil.parse_log_time(ts)
      end
    else
      None
    end
    match LiveFleet.read_file(
      _auth, base_val.add("/fleet-sentinel/state.json"))
    | let st: String val =>
      _handled = LiveFleet.count_handled(st)
    else
      None
    end
    match LiveFleet.read_file(
      _auth, base_val.add("/github-watch/state.tsv"))
    | let tsv: String val =>
      _threads = LiveFleet.count_lines(tsv)
    else
      None
    end
    match LiveFleet.read_file(
      _auth, base_val.add("/github-watch/watch.log"))
    | let wl: String val =>
      _watch_clock = LiveFleet.latest_clock_time(wl)
    else
      None
    end

  fun ref _pgrep_stage() =>
    if _stage >= 2 then
      _compose_and_notify()
      return
    end
    let which: String val =
      if _stage == 0 then "sentinel" else "watch" end
    let pattern: String val =
      if _stage == 0 then "sentinel.py --daemon"
      else "github-watch --daemon" end
    _stage = _stage + 1
    let pgrep = FilePath(FileAuth(_auth), "/usr/bin/pgrep")
    // argv[0] is the binary name — StartProcess passes args as argv.
    let args = Array[String](3)
    args.push("pgrep")
    args.push("-f")
    args.push(pattern)
    let no_vars: Array[String] val = recover val Array[String] end
    // StartProcess wants a ProcessNotify iso; hoist self to tag so the
    // constructor call infers iso, not ref^.
    let probe_tag: WatchdogsProbe tag = this
    let notifier: ProcessNotify iso = PgrepRunner(probe_tag, which)
    match StartProcess(
      _sp_auth,
      _bp_auth,
      consume notifier,
      pgrep,
      args.clone(),
      no_vars,
      None)
    | let pm: ProcessMonitor =>
      pm.done_writing()
    | let err: ProcessError =>
      pgrep_done(which, "")
    end

  be pgrep_done(which: String val, stdout: String val) =>
    let pid = _first_line(stdout)
    if which == "sentinel" then
      _sent_pid = pid
    else
      _watch_pid = pid
    end
    _pgrep_stage()

  fun ref _compose_and_notify() =>
    _running = false
    // Time.now is wall-clock epoch; Time.nanos is monotonic uptime —
    // ages need the epoch.
    let now_t = Time.now()
    let now = now_t._1
    let lines = Array[String val]

    // sentinel: liveness + sweep age, then the handled count.
    var s = String
    s.append("sentinel ")
    if _sent_pid.size() > 0 then
      s.append("UP (pid ")
      s.append(_sent_pid)
      s.push(')')
    else
      s.append("DOWN")
    end
    match _sent_ts
    | let ts: I64 =>
      s.append(" last ")
      s.append(Civil.age_text(now, ts))
    else
      None
    end
    lines.push(s.clone())
    match _handled
    | let n: USize =>
      lines.push(("           handled " + n.string()).clone())
    else
      None
    end

    // gh-watch: liveness + absolute last check (clock-only log), then
    // the thread count.
    var w = String
    w.append("gh-watch ")
    if _watch_pid.size() > 0 then
      w.append("UP (pid ")
      w.append(_watch_pid)
      w.push(')')
    else
      w.append("DOWN")
    end
    if _watch_clock.size() > 0 then
      w.append(" last ")
      w.append(_watch_clock)
    end
    lines.push(w.clone())
    match _threads
    | let n: USize =>
      lines.push(("           " + n.string() + " threads").clone())
    else
      None
    end

    _notify.watchdogs_update(lines.clone())

  fun _first_line(s: String box): String val =>
    """
    The first non-empty line of pgrep's output (a PID), or "" when the
    daemon is not running.
    """
    var i: USize = 0
    var line_start: USize = 0
    while i <= s.size() do
      if (i >= s.size()) or (_byte(s, i) == 0x0A) then
        if i > line_start then
          let out = String
          out.append(s.substring(line_start.isize(), i.isize()))
          return out.clone()
        end
        line_start = i + 1
      end
      i = i + 1
    end
    ""

  fun _byte(s: String box, i: USize): U8 =>
    try
      s(i)?
    else
      0
    end