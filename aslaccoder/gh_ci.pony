use "backpressure"
use "files"
use "json"
use "process"

class GhRunner is ProcessNotify
  """
  Collects one `gh run list` invocation's stdout and hands it (or the
  error) back to the fetching actor.
  """
  let _gh: GhCi tag
  let _repo: String val
  var _stdout: String ref = String
  var _done: Bool = false

  new create(gh: GhCi tag, repo: String val) =>
    _gh = gh
    _repo = repo

  fun ref stdout(process: ProcessMonitor ref, data: Array[U8] iso) =>
    _stdout.append(String.from_iso_array(consume data))

  fun ref stderr(process: ProcessMonitor ref, data: Array[U8] iso) =>
    // gh's diagnostics are not panel data.
    None

  fun ref failed(process: ProcessMonitor ref, err: ProcessError) =>
    if not _done then
      _done = true
      _gh.repo_failed(_repo, err.string())
    end

  fun ref dispose(
    process: ProcessMonitor ref,
    status: ProcessExitStatus)
    =>
    if not _done then
      _done = true
      _gh.repo_done(_repo, _stdout.clone())
    end


actor GhCi
  """
  Fetches the latest CI run per repo via the gh CLI — one subprocess at
  a time — and notifies once with every CI panel line.

  M2 v1: `gh run list --repo <repo> --json name,status,conclusion
  --limit 1` per repo; the repos are fixed (the brief's two). The
  refresh timer (M1.5) re-fetches every 30s; caching lands with M5.
  """
  let _auth: AmbientAuth
  let _sp_auth: StartProcessAuth
  let _bp_auth: ApplyReleaseBackpressureAuth
  let _notify: LiveNotify tag
  let _repos: Array[String val] val
  let _vars: Array[String] val
  let _lines: Array[String val] = Array[String val]
  var _index: USize = 0
  var _fetching: Bool = false

  new create(
    auth: AmbientAuth,
    notify: LiveNotify tag,
    repos: Array[String val] val,
    vars: Array[String] val)
    =>
    _auth = auth
    _sp_auth = StartProcessAuth(auth)
    _bp_auth = ApplyReleaseBackpressureAuth(auth)
    _notify = notify
    _repos = repos
    _vars = vars
    _fetching = true
    _next()

  fun ref _next() =>
    if _index >= _repos.size() then
      _fetching = false
      if _lines.size() == 0 then
        _notify.ci_error("gh returned no CI data")
      else
        _notify.ci_update(_lines.clone())
      end
      return
    end
    let repo: String val =
      try
        _repos(_index)?
      else
        ""
      end
    _index = _index + 1
    let gh = FilePath(FileAuth(_auth), "/usr/bin/gh")
    // argv[0] is the binary name — StartProcess passes args as argv.
    let args = Array[String](9)
    args.push("gh")
    args.push("run")
    args.push("list")
    args.push("--repo")
    args.push(repo)
    args.push("--json")
    args.push("name,status,conclusion")
    args.push("--limit")
    args.push("1")
    // StartProcess wants a ProcessNotify iso; a bare constructor call
    // holding a ref (this) infers ref^ instead, so hoist self to tag and
    // annotate the binding.
    let gh_tag: GhCi tag = this
    let runner: ProcessNotify iso = GhRunner(gh_tag, repo)
    match StartProcess(
      _sp_auth,
      _bp_auth,
      consume runner,
      gh,
      args.clone(),
      _vars,
      None)
    | let pm: ProcessMonitor =>
      pm.done_writing()
    | let err: ProcessError =>
      repo_failed(repo, err.string())
    end

  be repo_done(repo: String val, stdout: String val) =>
    let line = _ci_line(repo, stdout)
    if line.size() > 0 then
      _lines.push(line)
    end
    _next()

  be repo_failed(repo: String val, err: String val) =>
    // Honest error state: a repo whose gh call failed shows why instead
    // of silently vanishing from the panel.
    let line = String
    line.append(_short_repo(repo))
    line.push(' ')
    line.append(err)
    _lines.push(line.clone())
    _next()

  fun _short_repo(repo: String val): String val =>
    """
    The repo without its owner — the panel is narrow and the header
    already names the owner.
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
        // Found the last '/': everything after it is the repo name.
        return repo.substring((i + 1).isize())
      end
    end
    repo

  be refetch() =>
    // 'r' pulls fresh CI data; the panel keeps the last good snapshot
    // until the new one lands. An in-flight fetch is already fresh —
    // a second one would interleave two chains over the same state.
    if _fetching then
      return
    end
    _fetching = true
    _index = 0
    _lines.clear()
    _next()

  fun _ci_line(repo: String val, stdout: String val): String val =>
    """
    One line: "<repo> <workflow> <STATUS>" from the latest run's JSON.
    Empty when the output is unparseable or empty.
    """
    match JSONParser.parse(stdout)
    | let v: JSONValue =>
      match v
      | let arr: JSONArray =>
        if arr.size() > 0 then
          try
            match arr(0)?
            | let run: JSONObject =>
              let name = _json_str(run, "name")
              let status = _json_str(run, "status")
              let conclusion = _json_str(run, "conclusion")
              if (name.size() > 0) or (status.size() > 0) then
                let line = String
                line.append(_short_repo(repo))
                line.push(' ')
                line.append(name)
                line.push(' ')
                line.append(_display(status, conclusion))
                return line.clone()
              end
            else
              None
            end
          else
            None
          end
        end
      else
        None
      end
    | let _: JSONParseError =>
      None
    end
    ""

  fun _display(status: String val, conclusion: String val): String val =>
    if conclusion == "success" then
      "PASS"
    elseif conclusion == "failure" then
      "FAIL"
    elseif conclusion == "skipped" then
      "SKIP"
    elseif conclusion == "cancelled" then
      "CANCEL"
    elseif status == "in_progress" then
      "RUN"
    elseif status == "queued" then
      "QUEUED"
    elseif status.size() > 0 then
      status
    else
      "?"
    end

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