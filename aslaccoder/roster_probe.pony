use "json"
use "render"
use "time"

actor RosterProbe
  """
  The RIDERS and PARTNER QUEUE panels' data source (contract v1): reads
  the orchestrator's roster at ~/.local/share/fleet-rider/state.json
  and renders it.

  Schema v1: version/updated/budget{riders_today,limit,resets_utc}/
  roster[]{id,mission,repo,status,model,dispatched_utc,branch,note}.

  Rendering rules from the contract:
  - elapsed = now - dispatched_utc, computed deck-side
  - missing file -> "no roster"
  - unknown status -> rendered verbatim (queued riders go to the queue
    panel; everything else to RIDERS)
  - content stays ASCII in both display modes: separators are dots

  The writer is the orchestrator, event-driven — no fixed cadence to
  poll, so the probe re-reads on startup and on every refresh/tick.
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
    _load()

  be refetch() =>
    // Refresh re-reads; an in-flight load is already fresh.
    if _running then
      return
    end
    _load()

  fun ref _load() =>
    _running = true
    let base = String
    base.append(_home)
    base.append("/.local/share/fleet-rider/state.json")
    match LiveFleet.read_file(_auth, base.clone())
    | let text: String val =>
      _parse_and_notify(text)
    | None =>
      _running = false
      _notify.roster_update(
        _one_line("no roster"),
        _one_line("no roster"),
        None,
        "")
    end

  fun ref _parse_and_notify(text: String val) =>
    _running = false
    match JSONParser.parse(text)
    | let v: JSONValue =>
      match v
      | let root: JSONObject =>
        _render_root(root)
      else
        _notify.roster_update(
          _one_line("roster unparseable"),
          _one_line("roster unparseable"),
          None,
          "")
      end
    | let _: JSONParseError =>
      _notify.roster_update(
        _one_line("roster unparseable"),
        _one_line("roster unparseable"),
        None,
        "")
    end

  fun ref _render_root(root: JSONObject) =>
    // Budget: riders today / limit.
    var today: (I64 | None) = None
    var limit: (I64 | None) = None
    try
      match root("budget")?
      | let b: JSONObject =>
        today = _json_i64(b, "riders_today")
        limit = _json_i64(b, "limit")
      else
        None
      end
    else
      None
    end

    // Roster split: queued riders to the queue panel, the rest to RIDERS.
    let now_t = Time.now()
    let now = now_t._1
    let riders = Array[String val]
    let queue = Array[String val]
    var count: USize = 0
    try
      match root("roster")?
      | let arr: JSONArray =>
        count = arr.size()
        var i: USize = 0
        while i < count do
          try
            match arr(i)?
            | let r: JSONObject =>
              _render_rider(r, riders, queue, now)
            else
              None
            end
          else
            None
          end
          i = i + 1
        end
      else
        None
      end
    else
      None
    end

    var meta: (String val | None) = None
    var budget_seg: String val = ""
    match today
    | let t: I64 =>
      match limit
      | let l: I64 =>
        let m = String
        m.append(t.string())
        m.push('/')
        m.append(l.string())
        m.append(" today")
        meta = m.clone()
        let bs = String
        bs.append("riders ")
        bs.append(t.string())
        bs.push('/')
        bs.append(l.string())
        budget_seg = bs.clone()
      else
        None
      end
    else
      None
    end

    if count == 0 then
      _notify.roster_update(
        _one_line("roster empty"),
        _one_line("roster empty"),
        meta,
        "")
    else
      _notify.roster_update(riders.clone(), queue.clone(), meta, budget_seg)
    end

  fun _render_rider(
    r: JSONObject,
    riders: Array[String val],
    queue: Array[String val],
    now: I64)
    =>
    let id = _json_str(r, "id")
    let status = _json_str(r, "status")
    let repo = _short_repo(_json_str(r, "repo"))
    let branch = _json_str(r, "branch")
    let note = _json_str(r, "note")
    let dispatched = _json_str(r, "dispatched_utc")

    if status == "queued" then
      queue.push(id)
      queue.push(_detail(repo, branch, note))
    else
      // Status renders verbatim — known or unknown.
      var line = String
      line.append(id)
      line.push(' ')
      line.append(status)
      match Civil.parse_iso8601(dispatched)
      | let ts: I64 =>
        line.push(' ')
        line.append(Civil.age_text(now, ts))
      else
        None
      end
      riders.push(line.clone())
      riders.push(_detail(repo, branch, note))
    end

  fun _detail(
    repo: String val,
    branch: String val,
    note: String val)
    : String val
    =>
    // The continuation line: target and note, dot-separated (ASCII in
    // both display modes). The panel clips it; that is the panel's job.
    var s = String
    s.append("  ")
    s.append(repo)
    if branch.size() > 0 then
      s.append(" . ")
      s.append(branch)
    end
    if note.size() > 0 then
      s.append(" . ")
      s.append(note)
    end
    s.clone()

  fun _one_line(s: String val): Array[String val] val =>
    recover val
      let a = Array[String val]
      a.push(s)
      a
    end

  fun _short_repo(repo: String val): String val =>
    """
    The repo without its owner — the panel is narrow.
    """
    var i: USize = repo.size()
    while i > 0 do
      i = i - 1
      let b =
        try
          repo(i)?
        else
          0
        end
      if b == 0x2F then
        let out = String
        out.append(repo.substring((i + 1).isize()))
        return out.clone()
      end
    end
    repo

  fun _json_str(obj: JSONObject box, key: String val): String val =>
    try
      match obj(key)?
      | let s: String => s
      else
        ""
      end
    else
      ""
    end

  fun _json_i64(obj: JSONObject box, key: String val): (I64 | None) =>
    try
      match obj(key)?
      | let n: I64 => n
      | let f: F64 => f.i64()
      else
        None
      end
    else
      None
    end