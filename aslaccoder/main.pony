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
      Exit(0)
      return
    end

    if _has(args, "--version") then
      env.out.print("aslaccoder 0.6.0 (phase 6: TLS for base URLs)")
      Exit(0)
      return
    end

    match _parse(args)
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

    let tui = Tui(env.out, config)
    let signal_auth = SignalAuth(env.root)
    let term_auth = TerminalAuth(env.root)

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

  fun ref _parse(args: Array[String] val): (Config val | String val) =>
    var base_url: String val = "http://localhost:11434/v1"
    var model: String val = ""
    var api_key: (String val | None) = None
    var cwd: String val = ""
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

    if base_url.size() == 0 then
      return "--base-url must not be empty"
    end

    if resume then
      match db_url
      | None =>
        return "--resume requires --db-url"
      | let _: String val =>
        None
      end
    end

    // The workspace: an explicit --cwd (made absolute and clean), or the
    // process's working directory.
    let workspace: String val =
      if cwd.size() > 0 then
        Path.abs(Path.clean(cwd))
      else
        Path.cwd()
      end

    Config(
      base_url,
      model,
      api_key,
      workspace,
      auto_approve,
      mcp_path,
      db_url,
      resume,
      ca_bundle)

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
