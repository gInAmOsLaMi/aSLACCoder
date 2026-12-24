use "files"
use "time"

actor CmdProbe
  """
  The COMMAND channel (contract v1): the deck writes one file per
  command — "<epoch_secs>-<verb>.cmd", empty payload — into
  ~/.local/share/fleet-sentinel/cmd/. The sentinel consumes them FIFO
  (sorted filename order) at each sweep and moves them to cmd/done/;
  bad names get quarantined there with a log line.

  The PAUSED flag file is the pause truth: presence = paused. The strip
  shows the flag as state and the cmd files as the queue.

  Honest status: the sentinel's consumer is not live yet (queued behind
  a read-only lift on Eplok's repo), so issued commands accumulate
  unread until it lands — the pending count shows exactly that.
  """
  let _auth: AmbientAuth
  let _notify: LiveNotify tag
  let _home: String val
  var _running: Bool = false

  new create(
    auth: AmbientAuth,
    notify: LiveNotify tag,
    home: String val)
    =>
    _auth = auth
    _notify = notify
    _home = home
    _refresh()

  be refetch() =>
    // Refresh re-reads; an in-flight read is already fresh.
    if _running then
      return
    end
    _refresh()

  be issue(verb: String val) =>
    """
    Write one command file. The TUI validates the verb before calling;
    this double-checks so the channel can never write a bad name (those
    get quarantined by the consumer).
    """
    if not _valid_verb(verb) then
      return
    end
    let epoch_t = Time.now()
    let base = String
    base.append(_home)
    base.append("/.local/share/fleet-sentinel/cmd/")
    base.append(epoch_t._1.string())
    base.push('-')
    base.append(verb)
    base.append(".cmd")
    let fp = FilePath(FileAuth(_auth), base.clone())
    match CreateFile(fp)
    | let f: File =>
      // Empty payload: create and close.
      f.dispose()
    else
      None
    end
    _refresh()

  fun ref _refresh() =>
    _running = true
    let base = String
    base.append(_home)
    base.append("/.local/share/fleet-sentinel")
    let base_val: String val = base.clone()

    // Pending: count *.cmd files in cmd/.
    var pending: USize = 0
    let cmd_dir = FilePath(FileAuth(_auth), base_val.add("/cmd"))
    if cmd_dir.exists() then
      try
        with dir = Directory(cmd_dir)? do
          for e in dir.entries()?.values() do
            if _ends_with(e, ".cmd") then
              pending = pending + 1
            end
          end
        end
      else
        None
      end
    end

    // Pause truth: the flag file's presence.
    let paused =
      FilePath(FileAuth(_auth), base_val.add("/PAUSED")).exists()

    _running = false
    var s = String
    s.append("cmd ")
    s.append(pending.string())
    s.append(" pending")
    if paused then
      s.append(" . PAUSED")
    else
      s.append(" . active")
    end
    _notify.cmd_update(s.clone())

  fun _valid_verb(verb: String val): Bool =>
    (verb == "pause") or (verb == "resume") or (verb == "sweep")

  fun _ends_with(name: String box, suffix: String box): Bool =>
    if name.size() < suffix.size() then
      return false
    end
    name.at(suffix, (name.size() - suffix.size()).isize())