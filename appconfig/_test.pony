use "json"
use "pony_test"

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    test(_TestConfigPath)
    test(_TestHomeFromVars)
    test(_TestFromJson)
    test(_TestConfigMerge)


primitive \nodoc\ _Cfg
  fun obj(pairs: Array[(String, JSONValue)] val): JSONObject val =>
    var o = JSONObject()
    for entry in pairs.values() do
      o = o.update(entry._1, entry._2)
    end
    o

  fun or_fail(h: TestHelper, v: (String val | None)): String val =>
    match v
    | let s: String val => s
    | None =>
      h.fail("expected a string")
      ""
    end


class \nodoc\ iso _TestConfigPath is UnitTest
  fun name(): String => "appconfig/config-path"

  fun ref apply(h: TestHelper) =>
    match AppConfig.config_path("/home/pony")
    | let p: String val =>
      h.assert_eq[String]("/home/pony/.config/aslaccoder/config.json", p)
    | None =>
      h.fail("a home must produce a path")
    end

    match AppConfig.config_path("")
    | let p: String val =>
      h.fail(("empty home must not produce a path: ").add(p))
    | None =>
      None
    end


class \nodoc\ iso _TestHomeFromVars is UnitTest
  fun name(): String => "appconfig/home-from-vars"

  fun ref apply(h: TestHelper) =>
    let vars: Array[String] val =
      recover val ["PATH=/bin"; "HOME=/home/pony"; "X=1"] end
    h.assert_eq[String]("/home/pony", AppConfig.home_from_vars(vars))

    let no_home: Array[String] val = recover val ["PATH=/bin"] end
    h.assert_eq[String]("", AppConfig.home_from_vars(no_home))

    let empty_home: Array[String] val = recover val ["HOME="] end
    h.assert_eq[String]("", AppConfig.home_from_vars(empty_home))


class \nodoc\ iso _TestFromJson is UnitTest
  fun name(): String => "appconfig/from-json"

  fun ref apply(h: TestHelper) =>
    let full = _Cfg.obj(
      [
        ("base-url", "http://x/v1")
        ("model", "m1")
        ("api-key", "k")
        ("cwd", "/w")
        ("mcp", "/m")
        ("db-url", "host=/s")
        ("ca-bundle", "/c.pem")
      ])
    let cfg = AppConfig.from_json(full)
    h.assert_eq[String]("http://x/v1", _Cfg.or_fail(h, cfg.base_url))
    h.assert_eq[String]("m1", _Cfg.or_fail(h, cfg.model))
    h.assert_eq[String]("k", _Cfg.or_fail(h, cfg.api_key))
    h.assert_eq[String]("/w", _Cfg.or_fail(h, cfg.cwd))
    h.assert_eq[String]("/m", _Cfg.or_fail(h, cfg.mcp_path))
    h.assert_eq[String]("host=/s", _Cfg.or_fail(h, cfg.db_url))
    h.assert_eq[String]("/c.pem", _Cfg.or_fail(h, cfg.ca_bundle))

    // Missing keys fall through as None.
    let partial = _Cfg.obj([("model", "only")])
    let cfg2 = AppConfig.from_json(partial)
    h.assert_eq[String]("only", _Cfg.or_fail(h, cfg2.model))
    match cfg2.base_url
    | let s: String val => h.fail(("unexpected base-url: ").add(s))
    | None => None
    end

    // A non-string value is ignored, not fatal.
    let wrong = _Cfg.obj([("model", I64(42))])
    let cfg3 = AppConfig.from_json(wrong)
    match cfg3.model
    | let s: String val => h.fail(("number must not become a string: ").add(s))
    | None => None
    end


class \nodoc\ iso _TestConfigMerge is UnitTest
  fun name(): String => "appconfig/merge"

  fun ref apply(h: TestHelper) =>
    // Flag wins over file and default.
    h.assert_eq[String]("flag", ConfigMerge.str("flag", "file", "default"))
    // File wins over default when the flag is absent.
    h.assert_eq[String]("file", ConfigMerge.str(None, "file", "default"))
    // Default when both are absent.
    h.assert_eq[String]("default", ConfigMerge.str(None, None, "default"))

    // opt(): flag wins; file when flag absent; None when both absent.
    h.assert_eq[String]("flag", _Cfg.or_fail(h, ConfigMerge.opt("flag", "file")))
    h.assert_eq[String]("file", _Cfg.or_fail(h, ConfigMerge.opt(None, "file")))
    match ConfigMerge.opt(None, None)
    | let s: String val => h.fail(("both absent must be None: ").add(s))
    | None => None
    end
