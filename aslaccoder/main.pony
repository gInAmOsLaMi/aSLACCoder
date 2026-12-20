use "appconfig"
use "term"
use "signals"
use "constrained_types"
use "files"
use "llm"
use "mcpclient"
use "net"
use "sessions"
use "tools"

primitive SSLContexts
  """
  TLS trust configuration for https base URLs.

  The system store by default; a --ca-bundle PEM file when given (a
  bundle that fails to load is a startup error — the user asked for it
  explicitly). The system store failing to load falls back to an
  unconfigured context: http keeps working, and https reports a TLS
  error at connect time rather than crashing at startup.
  """
  fun system(): SSLContext val =>
    try
      recover
        SSLContext
          .> set_default_verify_paths()?
      end
    else
      recover SSLContext end
    end

  fun bundle(auth: FileAuth, path: String val): (SSLContext val | None) =>
    try
      recover
        SSLContext
          .> set_authority(FilePath(auth, path))?
      end
    else
      None
    end

actor Main
  """
  Command-line entry point: parse and validate configuration, then start
  the TUI and the agent.
  """
  // Holding the SIGINT handler keeps it registered for the process
  // lifetime; wait=true keeps the runtime alive until shutdown.
  var _sigint: (SignalHandler | None) = None

  new create(env: Env) =>
    let args = env.args

    if _has(args, "--help") or _has(args, "-h") then
      _usage(env.out)
      // No Exit here: returning lets the runtime drain buffered stdout
      // first. Exit(0) races the IO actor and can drop the output.
      return
    end

    if _has(args, "--version") then
      env.out.print("aslaccoder 0.7.1 (bugfix: terminal restore + flag flush)")
      return
    end

    // Import mode: --import <path> batch-imports exported opencode
    // sessions (brain-only) into the store and exits — no TUI.
    match _flag_value(args, "--import")
    | let path: String val =>
      _run_import(env, path)
      return
    | None =>
      None
    end

    match _parse(args, env)
    | let config: Config val =>
      // Validate the endpoint before any actor starts; actor
      // constructors cannot fail.
      match EndpointParser.parse(config.base_url)
      | let endpoint: LlmEndpoint val =>
        _start(env, config, endpoint)
      | let err: String val =>
        _Stderr.print(("error: ").add(err))
        Exit(2)
      end
    | let msg: String val =>
      _Stderr.print(("error: ").add(msg))
      _usage(env.out)
      Exit(2)
    end

  fun ref _start(env: Env, config: Config, endpoint: LlmEndpoint val) =>
    if not FilePath(FileAuth(env.root), config.cwd).exists() then
      _Stderr.print(("error: cwd does not exist: ").add(config.cwd))
      Exit(2)
      return
    end

    let term_auth = TerminalAuth(env.root)
    let tui = Tui(env.out, config, term_auth)
    let signal_auth = SignalAuth(env.root)

    // Decode stdin keystroke-by-keystroke, including escape sequences.
    // ANSITerm restores the terminal mode when disposed.
    let term =
      ANSITerm(
        signal_auth,
        term_auth,
        TuiInput(tui),
        env.input)

    // Feed stdin chunks into the decoder.
    env.input(recover _StdinFeed(term, tui) end, 256)

    // Ctrl-C: restore the terminal and exit.
    match MakeHandleableSignal(Sig.int())
    | let sig: HandleableSignal =>
      _sigint =
        SignalHandler(
          signal_auth,
          recover _SigIntNotify(tui) end,
          sig,
          true)
    | let _: ValidationFailure =>
      // SIGINT is whitelisted on every platform where this compiles.
      _Unreachable()
    end

    let agent = Agent(config, tui, endpoint, env.root)
    // The TLS trust store: --ca-bundle when given (a load failure is a
    // startup error), the system store otherwise.
    let ssl_ctx: (SSLContext val | None) =
      match config.ca_bundle
      | let p: String val =>
        SSLContexts.bundle(FileAuth(env.root), p)
      | None =>
        SSLContexts.system()
      end
    match ssl_ctx
    | let ctx: SSLContext val =>
      // Main holds the agent's tag, so it can build the client with the
      // agent as its streaming notify; the client lives as long as the app.
      let client =
        LlmClient(
          TCPConnectAuth(env.root),
          ctx,
          agent,
          endpoint,
          config.model,
          config.api_key)
      agent.attach(client)
    | None =>
      let p: String val =
        match config.ca_bundle
        | let c: String val => c
        else ""
        end
      _Stderr.print(("error: could not load CA bundle: ").add(p))
      Exit(2)
    end
    let tools = ToolRunner(env.root, config.cwd, agent)
    agent.attach_tools(tools)
    // The MCP server (when configured) is spawned immediately; the agent
    // holds the first turn until its tool list arrives or the server
    // proves unavailable. The server sees stdin EOF when this process
    // exits and shuts itself down.
    match config.mcp_path
    | let path: String val =>
      let mcp = MCPClient(
        env.root,
        path,
        config.cwd,
        env.vars,
        agent,
        agent)
      agent.attach_mcp(mcp)
    | None =>
      None
    end
    // Session persistence (when configured) connects immediately; the
    // agent holds the first turn until the session is ready — with any
    // restored history — or the database proves unavailable. Without
    // --db-url nothing touches the database at all.
    match config.db_url
    | let url: String val =>
      let store = SessionStore(
        env.out,
        url,
        config.cwd,
        config.model,
        config.resume,
        agent)
      agent.attach_sessions(store)
    | None =>
      None
    end
    tui.start(term, agent)

  fun ref _flag_value(
    args: Array[String] val,
    flag: String val)
    : (String val | None)
    =>
    """
    The value following `flag`, or None when the flag is absent.
    """
    var i: USize = 0
    var result: (String val | None) = None
    var found = false
    while (i < args.size()) and not found do
      try
        if args(i)? == flag then
          found = true
          if (i + 1) < args.size() then
            try
              result = args(i + 1)?
            end
          end
        end
      end
      i = i + 1
    end
    if found then
      result
    else
      None
    end

  fun ref _run_import(env: Env, path: String val) =>
    """
    Batch import mode: needs --db-url; enumerates the export files;
    hands them to the SessionImporter, which reports and exits.
    """
    match _flag_value(env.args, "--db-url")
    | None =>
      env.out.print("error: --import requires --db-url")
      Exit(2)
      return
    | let db_url: String val =>
      let files = _collect_json_files(env, path)
      if files.size() == 0 then
        env.out.print(("error: no session JSON files at ").add(path))
        Exit(2)
        return
      end
      env.out.print(
        ("importing ").add(files.size().string()).add(" session export(s)..."))
      SessionImporter(env.root, env.out, db_url, files)
    end

  fun ref _collect_json_files(
    env: Env,
    path: String val)
    : Array[String val] val
    =>
    let auth = FileAuth(env.root)
    let fp = FilePath(auth, path)
    let out = Array[String val]
    if fp.exists() then
      let is_dir: Bool =
        try
          FileInfo(fp)?.directory
        else
          false
        end
      if is_dir then
        try
          with dir = Directory(fp)? do
            for e in dir.entries()?.values() do
              if _ends_with_json(e) then
                let joined = String
                joined.append(path)
                joined.push('/')
                joined.append(e)
                out.push(joined.clone())
              end
            end
          end
        end
      else
        out.push(path)
      end
    end
    out.clone()

  fun ref _ends_with_json(name: String box): Bool =>
    if name.size() < 6 then
      return false
    end
    name.at(".json", (name.size() - 5).isize()) or
      name.at(".JSON", (name.size() - 5).isize())

  fun ref _parse(
    args: Array[String] val,
    env: Env)
    : (Config val | String val)
    =>
    // Command-line values: None means "not given" — the config file and
    // the built-in defaults fill the gaps.
    var base_url: (String val | None) = None
    var model: (String val | None) = None
    var api_key: (String val | None) = None
    var cwd: (String val | None) = None
    var auto_approve = false
    var mcp_path: (String val | None) = None
    var db_url: (String val | None) = None
    var resume = false
    var ca_bundle: (String val | None) = None
    var i: USize = 1

    while i < args.size() do
      match _get(args, i)
      | let arg: String val =>
        match arg
        | "--base-url" =>
          match _value(args, i + 1)
          | let v: String val =>
            base_url = v
            i = i + 1
          | None =>
            return "--base-url requires a value"
          end
        | "--model" =>
          match _value(args, i + 1)
          | let v: String val =>
            model = v
            i = i + 1
          | None =>
            return "--model requires a value"
          end
        | "--api-key" =>
          match _value(args, i + 1)
          | let v: String val =>
            api_key = v
            i = i + 1
          | None =>
            return "--api-key requires a value"
          end
        | "--cwd" =>
          match _value(args, i + 1)
          | let v: String val =>
            cwd = v
            i = i + 1
          | None =>
            return "--cwd requires a value"
          end
        | "--yolo" =>
          auto_approve = true
        | "--mcp" =>
          match _value(args, i + 1)
          | let v: String val =>
            mcp_path = v
            i = i + 1
          | None =>
            return "--mcp requires a value (path to the server binary)"
          end
        | "--db-url" =>
          match _value(args, i + 1)
          | let v: String val =>
            db_url = v
            i = i + 1
          | None =>
            return "--db-url requires a value (libpq conninfo)"
          end
        | "--resume" =>
          resume = true
        | "--ca-bundle" =>
          match _value(args, i + 1)
          | let v: String val =>
            ca_bundle = v
            i = i + 1
          | None =>
            return "--ca-bundle requires a value (PEM file)"
          end
        else
          return ("unrecognized argument: ").add(arg)
        end
      | None =>
        break
      end
      i = i + 1
    end

    // The config file fills the gaps: flags win, then the file, then the
    // built-in defaults. Empty file values count as absent.
    let file_cfg = AppConfig.load(env.root, env.vars)
    var f_base_url: (String val | None) = None
    var f_model: (String val | None) = None
    var f_api_key: (String val | None) = None
    var f_cwd: (String val | None) = None
    var f_mcp: (String val | None) = None
    var f_db_url: (String val | None) = None
    var f_ca_bundle: (String val | None) = None
    match file_cfg
    | let f: FileConfig val =>
      f_base_url = _nonempty(f.base_url)
      f_model = _nonempty(f.model)
      f_api_key = _nonempty(f.api_key)
      f_cwd = _nonempty(f.cwd)
      f_mcp = _nonempty(f.mcp_path)
      f_db_url = _nonempty(f.db_url)
      f_ca_bundle = _nonempty(f.ca_bundle)
    | None =>
      None
    end

    let base_url_final =
      ConfigMerge.str(base_url, f_base_url, "http://localhost:11434/v1")
    let model_final = ConfigMerge.str(model, f_model, "")
    let api_key_final = ConfigMerge.opt(api_key, f_api_key)
    let mcp_final = ConfigMerge.opt(mcp_path, f_mcp)
    let db_final = ConfigMerge.opt(db_url, f_db_url)
    let ca_final = ConfigMerge.opt(ca_bundle, f_ca_bundle)
    let cwd_final = ConfigMerge.opt(cwd, f_cwd)

    if base_url_final.size() == 0 then
      return "--base-url must not be empty"
    end

    if resume then
      match db_final
      | None =>
        return "--resume requires --db-url"
      | let _: String val =>
        None
      end
    end

    // The workspace: an explicit --cwd or config cwd (made absolute and
    // clean), or the process's working directory.
    let workspace: String val =
      match cwd_final
      | let c: String val =>
        if c.size() > 0 then
          Path.abs(Path.clean(c))
        else
          Path.cwd()
        end
      | None =>
        Path.cwd()
      end

    Config(
      base_url_final,
      model_final,
      api_key_final,
      workspace,
      auto_approve,
      mcp_final,
      db_final,
      resume,
      ca_final)

  fun ref _nonempty(v: (String val | None)): (String val | None) =>
    match v
    | let s: String val =>
      if s.size() > 0 then
        s
      else
        None
      end
    | None =>
      None
    end

  fun ref _get(args: Array[String] val, i: USize): (String val | None) =>
    if i < args.size() then
      try
        args(i)?
      else
        None
      end
    else
      None
    end

  fun ref _value(args: Array[String] val, i: USize): (String val | None) =>
    """
    The value at i, if present and not another flag.
    """
    match _get(args, i)
    | let v: String val =>
      if v.size() > 0 then
        try
          // 0x2D is '-': a value that starts with '-' is another flag.
          if v(0)? != 0x2D then
            v
          else
            None
          end
        else
          None
        end
      else
        None
      end
    | None =>
      None
    end

  fun ref _has(args: Array[String] val, flag: String val): Bool =>
    for a in args.values() do
      if a == flag then
        return true
      end
    end
    false

  fun ref _usage(out: OutStream) =>
    out.print("usage: aslaccoder [options]")
    out.print("")
    out.print("options:")
    out.print("  --base-url URL   OpenAI-compatible API base URL")
    out.print("                   (default: http://localhost:11434/v1)")
    out.print("  --model NAME     model name")
    out.print("  --api-key KEY    API key")
    out.print("  --cwd DIR        project directory the agent works in")
    out.print("  --yolo           skip confirmation prompts (not recommended)")
    out.print("  --mcp PATH       MCP server binary to spawn over stdio;")
    out.print("                   its tools are offered under the mcp__ prefix")
    out.print("  --db-url CONNINFO")
    out.print("                   libpq conninfo; enables session persistence")
    out.print("                   in PostgreSQL (e.g. \"host=/var/run/postgresql")
    out.print("                   user=me dbname=mydb\"; PGPASSWORD/.pgpass work)")
    out.print("  --import PATH    batch-import exported opencode sessions from")
    out.print("                   PATH (file or directory of *.json) into the")
    out.print("                   store — brain-only (dialogue, no tool bulk);")
    out.print("                   requires --db-url; exits after the report")
    out.print("  --resume         with --db-url: restore the most recent")
    out.print("                   session for this workspace")
    out.print("  --ca-bundle PEM  trust only this CA bundle for https base")
    out.print("                   URLs (default: the system trust store)")
    out.print("  -h, --help       show this help")
    out.print("  --version        show version")


primitive _Stderr
  fun print(msg: String) =>
    @fprintf(@pony_os_stderr(), "%s\n".cstring(), msg.cstring())


class _SigIntNotify is SignalNotify
  """
  Quit on Ctrl-C.
  """
  let _tui: Tui tag

  new create(tui: Tui tag) =>
    _tui = tui

  fun apply(times: U32): Bool =>
    _tui.request_quit()
    true
