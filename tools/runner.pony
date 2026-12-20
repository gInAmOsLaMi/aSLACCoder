use "backpressure"
use "files"
use "json"
use "llm"
use "process"

interface ToolNotify
  """
  Tool results flow back to the agent.
  """
  be tool_result(tool_call_id: String val, name: String val, result: String val)


primitive PathRejected
  """
  A tool path was rejected: outside the workspace or invalid.
  """


primitive Limits
  fun max_read(): USize => 65536
  fun max_edit(): USize => 1048576
  fun max_cmd_output(): USize => 32768
  fun max_matches(): USize => 100
  fun max_files(): USize => 500
  fun max_scan_file(): USize => 262144
  fun max_list(): USize => 200
  fun max_line(): USize => 200


primitive ToolMsg
  """
  Build result messages.
  """
  fun msg(text: String box): String iso^ =>
    var s: String ref = String
    s.append(text)
    s.clone()


class WorkspaceOps
  """
  Filesystem tool operations, confined to the workspace.

  Every path is resolved against the workspace and refused if it escapes.
  Resolution is lexical: `..` is collapsed and the cleaned path must stay
  inside. A symlink inside the workspace pointing outside is not caught
  here — creating one requires a confirmed run_command.

  Synchronous by design; the ToolRunner actor delegates to it and the
  unit tests drive it directly.
  """
  let _auth: AmbientAuth
  let _workspace: String val

  new create(auth: AmbientAuth, workspace: String val) =>
    _auth = auth
    _workspace = workspace

  fun resolve(input: String val): (String val | PathRejected) =>
    """
    Resolve a tool-supplied path against the workspace. Returns the
    absolute path — guaranteed inside the workspace — or PathRejected.
    """
    if input.size() == 0 then
      return PathRejected
    end
    let candidate: String val =
      if Path.is_abs(input) then
        Path.clean(input)
      else
        Path.clean(Path.join(_workspace, input))
      end
    if (candidate == _workspace) or _has_prefix(candidate, _workspace) then
      candidate
    else
      PathRejected
    end

  fun read_file(path: String val): String iso^ =>
    match resolve(path)
    | let resolved: String val =>
      let fp = FilePath(FileAuth(_auth), resolved)
      if not fp.exists() then
        return ToolMsg.msg(("file not found: ").add(path))
      end
      match OpenFile(fp)
      | let f: File =>
        let content: String val =
          f.read_string(Limits.max_read() + 1)
        var out: String ref = String
        if content.size() > Limits.max_read() then
          out.append(content.substring(0, Limits.max_read().isize()))
          out.append("\n[truncated: file larger than 64KB]")
        else
          out.append(content)
        end
        out.clone()
      | let _: FileErrNo =>
        ToolMsg.msg("could not open file")
      end
    | PathRejected =>
      ToolMsg.msg(("path is outside the workspace: ").add(path))
    end

  fun write_file(path: String val, content: String val): String iso^ =>
    match resolve(path)
    | let resolved: String val =>
      let fp = FilePath(FileAuth(_auth), resolved)
      // The model writes to paths like "notes/ideas.txt"; the folder
      // chain appears with the file.
      _make_parents(resolved)
      // CreateFile preserves existing content; overwrite semantics mean
      // removing the old file first.
      if fp.exists() then
        fp.remove()
      end
      match CreateFile(fp)
      | let f: File =>
        if f.write(content) then
          f.flush()
          var msg: String ref = String
          msg.append("wrote ")
          msg.append(content.size().string())
          msg.append(" bytes to ")
          msg.append(path)
          msg.clone()
        else
          ToolMsg.msg("write failed")
        end
      | let _: FileErrNo =>
        ToolMsg.msg("could not create file")
      end
    | PathRejected =>
      ToolMsg.msg(("path is outside the workspace: ").add(path))
    end

  fun edit_file(
    path: String val,
    old_string: String val,
    new_string: String val)
    : String iso^
    =>
    if old_string.size() == 0 then
      return ToolMsg.msg("old_string must not be empty")
    end
    match resolve(path)
    | let resolved: String val =>
      let fp = FilePath(FileAuth(_auth), resolved)
      if not fp.exists() then
        return ToolMsg.msg(("file not found: ").add(path))
      end
      match OpenFile(fp)
      | let f: File =>
        let content: String val =
          f.read_string(Limits.max_edit() + 1)
        if content.size() > Limits.max_edit() then
          return ToolMsg.msg("file too large to edit (1MB cap)")
        end
        let idx1: ISize =
          try
            content.find(old_string)?
          else
            return ToolMsg.msg(("old_string not found in file: ").add(path))
          end
        // Reject ambiguous matches: the replacement must be unique.
        try
          content.find(old_string, idx1 + 1)?
          return ToolMsg.msg(
            "old_string occurs more than once; provide more surrounding " +
              "text to make it unique")
        end
        var out: String ref = String
        out.append(content.substring(0, idx1))
        out.append(new_string)
        out.append(content.substring(idx1 + old_string.size().isize()))
        fp.remove()
        match CreateFile(fp)
        | let wf: File =>
          if wf.write(out) then
            wf.flush()
            ToolMsg.msg(("edited ").add(path))
          else
            ToolMsg.msg("write failed")
          end
        | let _: FileErrNo =>
          ToolMsg.msg("could not write file")
        end
      | let _: FileErrNo =>
        ToolMsg.msg("could not open file")
      end
    | PathRejected =>
      ToolMsg.msg(("path is outside the workspace: ").add(path))
    end

  fun list_dir(path: String val): String iso^ =>
    match resolve(path)
    | let resolved: String val =>
      let fp = FilePath(FileAuth(_auth), resolved)
      if not fp.exists() then
        return ToolMsg.msg(("directory not found: ").add(path))
      end
      try
        with dir = Directory(fp)? do
          let entries: Array[String] val = dir.entries()?
          let total = entries.size()
          var out: String ref = String
          var count: USize = 0
          for e in entries.values() do
            if (e != ".") and (e != "..") then
              if count < Limits.max_list() then
                if count > 0 then
                  out.push('\n')
                end
                out.append(e)
                count = count + 1
              end
            end
          end
          if total > Limits.max_list() then
            out.append("\n[... truncated]")
          end
          if out.size() == 0 then
            ToolMsg.msg("(empty directory)")
          else
            out.clone()
          end
        end
      else
        ToolMsg.msg("could not read directory")
      end
    | PathRejected =>
      ToolMsg.msg(("path is outside the workspace: ").add(path))
    end

  fun search(pattern: String val, path: String val): String iso^ =>
    if pattern.size() == 0 then
      return ToolMsg.msg("empty search pattern")
    end
    match resolve(path)
    | let resolved: String val =>
      let root = FilePath(FileAuth(_auth), resolved)
      if not root.exists() then
        return ToolMsg.msg(("directory not found: ").add(path))
      end
      let handler =
        SearchHandler(FileAuth(_auth), pattern, _workspace)
      root.walk(handler)
      let results = handler.results()
      if results.size() == 0 then
        return ToolMsg.msg(("no matches for: ").add(pattern))
      end
      var out: String ref = String
      for r in results.values() do
        if out.size() > 0 then
          out.push('\n')
        end
        out.append(r)
      end
      if handler.truncated() then
        out.append("\n[... more matches exist]")
      end
      out.clone()
    | PathRejected =>
      ToolMsg.msg(("path is outside the workspace: ").add(path))
    end

  fun _has_prefix(candidate: String val, prefix: String val): Bool =>
    // True when candidate is prefix + '/' + something.
    if candidate.size() <= prefix.size() then
      return false
    end
    if _byte_at(candidate, prefix.size()) != 0x2F then
      return false
    end
    var i: USize = 0
    while i < prefix.size() do
      if _byte_at(candidate, i) != _byte_at(prefix, i) then
        return false
      end
      i = i + 1
    end
    true

  fun _make_parents(resolved: String val) =>
    """
    Create the directory chain above a file path. Errors are ignored: a
    directory that already exists (or sits above the workspace) is fine,
    and CreateFile reports a genuine failure with a clearer message.
    """
    var prefix: String ref = String
    var i: USize = 0
    while i < resolved.size() do
      if _byte_at(resolved, i) == 0x2F then
        if prefix.size() > 0 then
          FilePath(FileAuth(_auth), prefix.clone()).mkdir()
        end
        prefix.push('/')
      else
        prefix.push(_byte_at(resolved, i))
      end
      i = i + 1
    end

  fun _byte_at(s: String box, i: USize): U8 =>
    try
      s(i)?
    else
      0
    end


actor ToolRunner
  """
  Executes tool calls inside the workspace jail.

  Filesystem tools delegate to WorkspaceOps (synchronous); shell commands
  run through StartProcess with the workspace as their working directory
  and report back from the process callbacks.
  """
  let _auth: AmbientAuth
  let _workspace: String val
  let _ws: WorkspaceOps
  let _notify: ToolNotify tag
  let _sp_auth: StartProcessAuth
  let _bp_auth: ApplyReleaseBackpressureAuth

  new create(
    auth: AmbientAuth,
    workspace: String val,
    notify: ToolNotify tag)
    =>
    _auth = auth
    _workspace = workspace
    _ws = WorkspaceOps(auth, workspace)
    _notify = notify
    _sp_auth = StartProcessAuth(auth)
    _bp_auth = ApplyReleaseBackpressureAuth(auth)

  be execute(tc: LlmToolCall val) =>
    """
    Run one tool call and deliver its result.
    """
    if tc.name == ToolNames.run_command() then
      _run_command(tc)
    else
      _notify.tool_result(tc.id, tc.name, _run_sync(tc))
    end

  fun ref _run_sync(tc: LlmToolCall val): String iso^ =>
    match _args(tc)
    | let args: JSONObject val =>
      if tc.name == ToolNames.read_file() then
        match _arg_str(args, "path")
        | let p: String val => _ws.read_file(p)
        | None => ToolMsg.msg("missing argument: path")
        end
      elseif tc.name == ToolNames.write_file() then
        match _arg_str(args, "path")
        | let p: String val =>
          match _arg_str(args, "content")
          | let c: String val => _ws.write_file(p, c)
          | None => ToolMsg.msg("missing argument: content")
          end
        | None => ToolMsg.msg("missing argument: path")
        end
      elseif tc.name == ToolNames.edit_file() then
        match _arg_str(args, "path")
        | let p: String val =>
          match _arg_str(args, "old_string")
          | let old: String val =>
            match _arg_str(args, "new_string")
            | let replacement: String val =>
              _ws.edit_file(p, old, replacement)
            | None => ToolMsg.msg("missing argument: new_string")
            end
          | None => ToolMsg.msg("missing argument: old_string")
          end
        | None => ToolMsg.msg("missing argument: path")
        end
      elseif tc.name == ToolNames.list_dir() then
        let p: String val =
          match _arg_str(args, "path")
          | let s: String val => s
          | None => "."
          end
        _ws.list_dir(p)
      elseif tc.name == ToolNames.search() then
        match _arg_str(args, "pattern")
        | let pattern: String val =>
          let p: String val =
            match _arg_str(args, "path")
            | let s: String val => s
            | None => "."
            end
          _ws.search(pattern, p)
        | None => ToolMsg.msg("missing argument: pattern")
        end
      else
        ToolMsg.msg(("unknown tool: ").add(tc.name))
      end
    | let err: String val =>
      ToolMsg.msg(err)
    end

  fun _args(tc: LlmToolCall val): (JSONObject val | String val) =>
    """
    Parse the tool call's JSON arguments.
    """
    if tc.arguments.size() == 0 then
      return JSONObject()
    end
    match JSONParser.parse(tc.arguments)
    | let v: JSONValue =>
      match v
      | let obj: JSONObject =>
        return obj
      end
      "tool arguments are not a JSON object"
    | let _: JSONParseError =>
      "tool arguments are not valid JSON"
    end

  fun _arg_str(args: JSONObject box, key: String val): (String val | None) =>
    try
      match args(key)?
      | let s: String =>
        return s
      end
    end
    None

  fun _run_command(tc: LlmToolCall val) =>
    match _args(tc)
    | let args: JSONObject val =>
      match _arg_str(args, "command")
      | let command: String val =>
        _spawn_shell(tc, command)
      | None =>
        _notify.tool_result(
          tc.id,
          tc.name,
          ToolMsg.msg("missing argument: command"))
      end
    | let err: String val =>
      _notify.tool_result(tc.id, tc.name, ToolMsg.msg(err))
    end

  fun _spawn_shell(tc: LlmToolCall val, command: String val) =>
    let shell = FilePath(FileAuth(_auth), "/bin/sh")
    let wd = FilePath(FileAuth(_auth), _workspace)
    let args = Array[String](3)
    args.push("sh")
    args.push("-c")
    args.push(command)
    let args_val: Array[String] val = args.clone()
    let vars = Array[String](2)
    vars.push("PATH=/usr/local/bin:/usr/bin:/bin")
    vars.push("HOME=".add(_workspace))
    let vars_val: Array[String] val = vars.clone()
    match StartProcess(
      _sp_auth,
      _bp_auth,
      ShellOutput(_notify, tc.id, tc.name),
      shell,
      args_val,
      vars_val,
      wd)
    | let pm: ProcessMonitor =>
      // The command does not read stdin; close it so the child never
      // waits on it.
      pm.done_writing()
    | let err: ProcessError =>
      _notify.tool_result(
        tc.id,
        tc.name,
        ToolMsg.msg(("could not start command: ").add(err.string())))
    end


class ShellOutput is ProcessNotify
  """
  Collects a shell command's output and reports the completed result.
  Output is drained even past the cap so the child never blocks on a
  full pipe.
  """
  let _notify: ToolNotify tag
  let _tc_id: String val
  let _name: String val
  var _stdout: String ref = String
  var _stderr: String ref = String
  var _capped: Bool = false
  var _done: Bool = false

  new create(notify: ToolNotify tag, tc_id: String val, name: String val) =>
    _notify = notify
    _tc_id = tc_id
    _name = name

  fun ref stdout(process: ProcessMonitor ref, data: Array[U8] iso) =>
    _stdout.append(String.from_iso_array(consume data))
    if _stdout.size() > Limits.max_cmd_output() then
      _stdout.truncate(Limits.max_cmd_output())
      _capped = true
    end

  fun ref stderr(process: ProcessMonitor ref, data: Array[U8] iso) =>
    _stderr.append(String.from_iso_array(consume data))
    if _stderr.size() > Limits.max_cmd_output() then
      _stderr.truncate(Limits.max_cmd_output())
      _capped = true
    end

  fun ref failed(process: ProcessMonitor ref, err: ProcessError) =>
    if _done then
      return
    end
    _done = true
    _notify.tool_result(
      _tc_id,
      _name,
      ToolMsg.msg(("process error: ").add(err.string())))

  fun ref dispose(
    process: ProcessMonitor ref,
    status: ProcessExitStatus)
    =>
    if _done then
      return
    end
    _done = true
    var msg: String ref = String
    if _stdout.size() > 0 then
      msg.append(_stdout)
    end
    if _stderr.size() > 0 then
      if msg.size() > 0 then
        msg.append("\n")
      end
      msg.append("[stderr]\n")
      msg.append(_stderr)
    end
    match status
    | let exited: Exited =>
      msg.append("\n[exit ")
      msg.append(exited.exit_code().string())
      msg.append("]")
    | let signaled: Signaled =>
      msg.append("\n[killed by signal ")
      msg.append(signaled.signal().string())
      msg.append("]")
    end
    if _capped then
      msg.append("\n[output truncated]")
    end
    if msg.size() == 0 then
      msg.append("(no output)")
    end
    _notify.tool_result(_tc_id, _name, msg.clone())


class SearchHandler is WalkHandler
  """
  Collects pattern matches while a FilePath.walk descends the tree.
  """
  let _fa: FileAuth
  let _pattern: String val
  let _base: String val
  let _results: Array[String ref] = Array[String ref]
  var _matches: USize = 0
  var _files: USize = 0
  var _trunc: Bool = false

  new create(fa: FileAuth, pattern: String val, base: String val) =>
    _fa = fa
    _pattern = pattern
    _base = base

  fun ref results(): Array[String ref] =>
    _results

  fun truncated(): Bool =>
    _trunc

  fun ref apply(dir_path: FilePath, dir_entries: Array[String] ref) =>
    if _matches >= Limits.max_matches() then
      _trunc = true
      // Prune before iterating: the walker then descends nowhere.
      dir_entries.clear()
      return
    end
    for e in dir_entries.values() do
      if _matches >= Limits.max_matches() then
        // Stop scanning this directory; pruning happens in the next
        // apply() call, before any iteration.
        return
      end
      if (e != ".") and (e != "..") then
        try
          let full = dir_path.join(e)?
          let info = FileInfo(full)?
          if not info.directory then
            _files = _files + 1
            if _files <= Limits.max_files() then
              _scan(full)
            else
              _trunc = true
            end
          end
        end
      end
    end

  fun ref _scan(full: FilePath) =>
    match OpenFile(full)
    | let f: File =>
      let content: String val = f.read_string(Limits.max_scan_file())
      var pos: USize = 0
      var lineno: USize = 0
      var done = false
      while not done do
        lineno = lineno + 1
        var nl: (ISize | None) = None
        try
          nl = content.find("\n", pos.isize())?
        end
        let line: String val =
          match nl
          | let n: ISize =>
            let l: String val = content.substring(pos.isize(), n)
            pos = (n + 1).usize()
            l
          | None =>
            let l: String val = content.substring(pos.isize())
            done = true
            l
          end
        if (line.size() > 0) and (_matches < Limits.max_matches()) then
          try
            line.find(_pattern)?
            _matches = _matches + 1
            let entry: String ref = String
            let rel: String val =
              try
                Path.rel(_base, full.path)?
              else
                full.path
              end
            entry.append(rel)
            entry.push(':')
            entry.append(lineno.string())
            entry.append(": ")
            if line.size() > Limits.max_line() then
              entry.append(line.substring(0, Limits.max_line().isize()))
            else
              entry.append(line)
            end
            _results.push(entry)
          end
        end
      end
    | let _: FileErrNo =>
      None
    end
