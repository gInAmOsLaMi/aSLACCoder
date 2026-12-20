use "files"
use "json"

use @fprintf[I32](stream: Pointer[U8] tag, fmt: Pointer[U8] tag, ...)
use @pony_os_stderr[Pointer[U8]]()

class val FileConfig
  """
  Values read from the config file. None means "not in the file"; the
  caller falls through to the next source.
  """
  let base_url: (String val | None)
  let model: (String val | None)
  let api_key: (String val | None)
  let cwd: (String val | None)
  let mcp_path: (String val | None)
  let db_url: (String val | None)
  let ca_bundle: (String val | None)

  new val create(
    base_url': (String val | None) = None,
    model': (String val | None) = None,
    api_key': (String val | None) = None,
    cwd': (String val | None) = None,
    mcp_path': (String val | None) = None,
    db_url': (String val | None) = None,
    ca_bundle': (String val | None) = None)
    =>
    base_url = base_url'
    model = model'
    api_key = api_key'
    cwd = cwd'
    mcp_path = mcp_path'
    db_url = db_url'
    ca_bundle = ca_bundle'


primitive ConfigMerge
  """
  One resolution slot: the CLI flag wins, then the config file, then the
  built-in default.
  """
  fun str(
    flag: (String val | None),
    from_file: (String val | None),
    default: String val)
    : String val
    =>
    match flag
    | let v: String val => v
    | None =>
      match from_file
      | let fv: String val => fv
      | None => default
      end
    end

  fun opt(
    flag: (String val | None),
    from_file: (String val | None))
    : (String val | None)
    =>
    match flag
    | let v: String val => v
    | None => from_file
    end


primitive AppConfig
  """
  Loading of ~/.config/aslaccoder/config.json.

  The pure pieces — path building, HOME lookup, JSON extraction, merge —
  are unit tested; load() adds the file read and reports a broken file
  on stderr without failing the run.
  """
  fun home_from_vars(vars: Array[String] val): String val =>
    let prefix: String val = "HOME="
    for kv in vars.values() do
      if kv.at(prefix, 0) then
        return kv.substring(prefix.size().isize())
      end
    end
    ""

  fun config_path(home: String val): (String val | None) =>
    if home.size() == 0 then
      return None
    end
    let p: String ref = String
    p.append(home)
    p.append("/.config/aslaccoder/config.json")
    p.clone()

  fun from_json(obj: JSONObject box): FileConfig val =>
    FileConfig(
      _field(obj, "base-url"),
      _field(obj, "model"),
      _field(obj, "api-key"),
      _field(obj, "cwd"),
      _field(obj, "mcp"),
      _field(obj, "db-url"),
      _field(obj, "ca-bundle"))

  fun _field(obj: JSONObject box, key: String val): (String val | None) =>
    try
      match obj(key)?
      | let s: String => s
      else
        // A non-string value is a mistake in the file; ignore that key.
        None
      end
    end

  fun load(root: AmbientAuth, vars: Array[String] val): (FileConfig val | None) =>
    match config_path(home_from_vars(vars))
    | let path: String val =>
      let fp = FilePath(FileAuth(root), path)
      if not fp.exists() then
        // No config file is the normal case; stay quiet.
        return None
      end
      match OpenFile(fp)
      | let f: File =>
        let content: String val = f.read_string(65536)
        match JSONParser.parse(content)
        | let v: JSONValue =>
          match v
          | let obj: JSONObject =>
            return from_json(obj)
          else
            _warn(("config file is not a JSON object: ").add(path))
          end
        | let _: JSONParseError =>
          _warn(("config file is not valid JSON: ").add(path))
        end
      | let _: FileErrNo =>
        _warn(("config file could not be read: ").add(path))
      end
      None
    | None =>
      None
    end

  fun _warn(msg: String val) =>
    @fprintf(@pony_os_stderr(), "warning: %s\n".cstring(), msg.cstring())