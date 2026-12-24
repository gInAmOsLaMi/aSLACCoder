use "appconfig"
use "cli"
use "term"
use "signals"
use "constrained_types"
use "files"
use "llm"
use "mcpclient"
use "net"
use "sessions"
use "time"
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
    let cs =
      try
        CommandSpec.leaf(
          "aslaccoder",
          "Terminal AI coding agent: TUI chat, tools, MCP, session persistence",
          [
            OptionSpec.string(
              "base-url",
              "OpenAI-compatible API base URL"
                + " (default: http://localhost:11434/v1)" where default' = "")?
            OptionSpec.string("model", "model name" where default' = "")?
            OptionSpec.string("api-key", "API key" where default' = "")?
            OptionSpec.string(
              "cwd",
              "project directory the agent works in" where default' = "")?
            OptionSpec.bool(
              "yolo",
              "skip confirmation prompts (not recommended)" where default' = false)?
            OptionSpec.string(
              "mcp",
              "MCP server binary to spawn over stdio;"
                + " its tools are offered under the mcp__ prefix" where default' = "")?
            OptionSpec.string(
              "db-url",
              "libpq conninfo; enables session persistence in PostgreSQL"
                + " (PGPASSWORD/.pgpass work)" where default' = "")?
            OptionSpec.string(
              "import",
              "batch-import exported opencode sessions from PATH"
                + " (file or directory of *.json), brain-only;"
                + " requires --db-url; exits after the report" where default' = "")?
            OptionSpec.bool(
              "resume",
              "with --db-url: restore the most recent session"
                + " for this workspace" where default' = false)?
            OptionSpec.string(
              "ca-bundle",
              "trust only this CA bundle for https base URLs"
                + " (default: the system trust store)" where default' = "")?
            OptionSpec.bool(
              "version",
              "print the version and exit" where default' = false)?
          ])?
          .> add_help()?
      else
        env.err.print("aslaccoder: internal command-spec error")
        env.exitcode(1)
        return
      end

    let cmd =
      match CommandParser(cs).parse(env.args, env.vars)
      | let c: Command => c
      | let ch: CommandHelp =>
        // No Exit here: returning lets the runtime drain buffered
        // stdout first. Exit(0) races the IO actor and can drop output.
        ch.print_help(env.out)
        return
      | let se: SyntaxError =>
        env.out.print(se.string())
        env.exitcode(1)
        return
      end

    if cmd.option("version").bool() then
      env.out.print("aslaccoder 0.7.2 (cli flag parsing)")
      return
    end

    // Import mode: --import <path> batch-imports exported opencode
    // sessions (brain-only) into the store and exits — no TUI.
    let import_path = cmd.option("import").string()
    if import_path.size() > 0 then
      _run_import(env, import_path, _some(cmd.option("db-url").string()))
      return
    end

    match _config(cmd, env)
    | let config: Config val =>
      // Validate the endpoint before any actor starts; actor
      // constructors cannot fail.
      match EndpointParser.parse(config.base_url)
      | let endpoint: LlmEndpoint val =>
        _start(env, config, endpoint)
      | let err: String val =>
        _Stderr.print(("error: ").add(err))
        Exit(2)
        return
      end
    | let msg: String val =>
      _Stderr.print(("error: ").add(msg))
      _Stderr.print("run 'aslaccoder --help' for the options")
      Exit(2)
      return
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

    // --- Fleet dashboard: live probes + refresh timer ---
    // The dashboard view (Tab toggles to it) renders fleet-ops panels
    // fed by these probes. They auto-fetch on create and every 30s via
    // the refresh timer; each panel keeps its last good snapshot.
    let home = _home_from(env.vars)
    let vars = Array[String](2)
    vars.push("PATH=/usr/local/bin:/usr/bin:/bin")
    vars.push("HOME=".add(home))
    let repos = Array[String val](2)
    repos.push("gInAmOsLaMi/pony-webframework")
    repos.push("gInAmOsLaMi/PonyIRCBot")
    let gh = GhCi(env.root, tui, repos.clone(), vars.clone())
    tui.ci_source(gh)
    let disk = DiskProbe(env.root, tui, vars.clone())
    tui.disk_source(disk)
    let watchdogs = WatchdogsProbe(env.root, tui, home)
    tui.watchdogs_source(watchdogs)
    let roster = RosterProbe(env.root, tui, home)
    tui.roster_source(roster)
    let cmds = CmdProbe(env.root, tui, home)
    tui.cmd_source(cmds)
    let timers = Timers()
    let notifier: TimerNotify iso = RefreshTick(tui)
    let timer = Timer(consume notifier, 5_000_000_000, 30_000_000_000)
    timers(consume timer)
    tui.timer_source(timers)

  fun ref _home_from(vars: Array[String] val): String val =>
    """
    HOME from the environment's KEY=VALUE list; empty when absent.
    """
    let prefix: String val = "HOME="
    for kv in vars.values() do
      if kv.at(prefix, 0) then
        return kv.substring(prefix.size().isize())
      end
    end
    ""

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

  fun ref _run_import(
    env: Env,
    path: String val,
    db_url: (String val | None))
    =>
    """
    Batch import mode: needs --db-url; enumerates the export files;
    hands them to the SessionImporter, which reports and exits.
    """
    match db_url
    | None =>
      env.out.print("error: --import requires --db-url")
      // Natural exit with the code set: env.out is buffered and Exit
      // would race the write.
      env.exitcode(2)
      return
    | let url: String val =>
      let files = _collect_json_files(env, path)
      if files.size() == 0 then
        env.out.print(("error: no session JSON files at ").add(path))
        env.exitcode(2)
        return
      end
      env.out.print(
        ("importing ").add(files.size().string()).add(" session export(s)..."))
      SessionImporter(env.root, env.out, url, files)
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

  fun ref _config(cmd: Command, env: Env): (Config val | String val) =>
    // Command-line values: the cli package's absent default is the
    // empty string; _some turns it into None — empty counts as absent,
    // like the config file's values. The file and the built-in defaults
    // fill the gaps.
    let base_url = _some(cmd.option("base-url").string())
    let model = _some(cmd.option("model").string())
    let api_key = _some(cmd.option("api-key").string())
    let cwd = _some(cmd.option("cwd").string())
    let auto_approve = cmd.option("yolo").bool()
    let mcp_path = _some(cmd.option("mcp").string())
    let db_url = _some(cmd.option("db-url").string())
    let resume = cmd.option("resume").bool()
    let ca_bundle = _some(cmd.option("ca-bundle").string())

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

  fun ref _some(s: String box): (String val | None) =>
    """
    A non-empty option value as Some; the cli package's empty default
    for absent options becomes None — empty counts as absent, like the
    config file's values.
    """
    if s.size() > 0 then
      let v = String
      v.append(s)
      v.clone()
    else
      None
    end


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
