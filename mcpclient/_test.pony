use "json"
use "pony_test"

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    test(_TestNaming)
    test(_TestToOpenai)
    test(_TestSchemas)
    test(_TestResultText)
    test(_TestErrorMessage)


primitive \nodoc\ _McpUtil
  fun obj(pairs: Array[(String, JSONValue)] val): JSONObject val =>
    var o = JSONObject()
    for entry in pairs.values() do
      o = o.update(entry._1, entry._2)
    end
    o

  fun arr(items: Array[JSONValue] val): JSONArray val =>
    var a = JSONArray()
    for i in items.values() do
      a = a.push(i)
    end
    a


class \nodoc\ iso _TestNaming is UnitTest
  fun name(): String => "mcp/naming"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[String]("mcp__", MCPTools.prefix())
    h.assert_true(MCPTools.is_mcp("mcp__fetch"))
    h.assert_false(MCPTools.is_mcp("read_file"))
    h.assert_false(MCPTools.is_mcp(""))
    h.assert_eq[String]("fetch", MCPTools.bare("mcp__fetch"))
    h.assert_eq[String](
      "browser_fetch",
      MCPTools.bare("mcp__browser_fetch"))


class \nodoc\ iso _TestToOpenai is UnitTest
  fun name(): String => "mcp/to-openai"

  fun ref apply(h: TestHelper) =>
    let params = _McpUtil.obj(
      [("type", "object"); ("required", _McpUtil.arr(["url"]))])
    let tool = _McpUtil.obj(
      [
        ("name", "fetch")
        ("description", "Fetch web page via curl")
        ("inputSchema", params)
      ])
    match MCPTools.to_openai(tool)
    | let schema: JSONObject val =>
      h.assert_eq[String]("function", _str_of(h, schema, "type"))
      match _get(schema, "function")
      | let fn: JSONObject =>
        h.assert_eq[String]("mcp__fetch", _str_of(h, fn, "name"))
        h.assert_eq[String](
          "Fetch web page via curl",
          _str_of(h, fn, "description"))
        match _get(fn, "parameters")
        | let p: JSONObject =>
          h.assert_eq[String]("object", _str_of(h, p, "type"))
        else
          h.fail("parameters must travel with the schema")
        end
      else
        h.fail("function object missing from the schema")
      end
    | None =>
      h.fail("a named tool must translate")
    end

    // No name: skipped.
    let nameless = _McpUtil.obj([("description", "x")])
    match MCPTools.to_openai(nameless)
    | let _: JSONObject val =>
      h.fail("a nameless tool must not translate")
    | None =>
      None
    end

    // No description or schema: still a valid schema with just a name.
    let bare_tool = _McpUtil.obj([("name", "solo")])
    match MCPTools.to_openai(bare_tool)
    | let schema: JSONObject val =>
      match _get(schema, "function")
      | let fn: JSONObject =>
        h.assert_eq[String]("mcp__solo", _str_of(h, fn, "name"))
      else
        h.fail("function object missing from the schema")
      end
    | None =>
      h.fail("a named tool must translate")
    end

  fun _get(obj: JSONObject box, key: String val): (JSONValue | None) =>
    try
      obj(key)?
    end

  fun _str_of(
    h: TestHelper,
    obj: JSONObject box,
    key: String val)
    : String val
    =>
    match _get(obj, key)
    | let s: String =>
      s
    else
      h.fail(("string field missing or not a string: ").add(key))
      ""
    end


class \nodoc\ iso _TestSchemas is UnitTest
  fun name(): String => "mcp/schemas"

  fun ref apply(h: TestHelper) =>
    let t1 = _McpUtil.obj([("name", "fetch")])
    let t2 = _McpUtil.obj([("name", "browser_fetch")])
    let bad = _McpUtil.obj([("description", "no name")])
    let tools = _McpUtil.arr([t1; t2; bad])
    let schemas = MCPTools.schemas(tools)
    h.assert_eq[USize](2, schemas.size())
    // The empty list stays empty.
    h.assert_eq[USize](0, MCPTools.schemas(JSONArray()).size())


class \nodoc\ iso _TestResultText is UnitTest
  fun name(): String => "mcp/result-text"

  fun ref apply(h: TestHelper) =>
    let item1 = _McpUtil.obj(
      [("type", "text"); ("text", "line one")])
    let item2 = _McpUtil.obj(
      [("type", "text"); ("text", "line two")])
    let result = _McpUtil.obj(
      [("content", _McpUtil.arr([item1; item2]))])
    let response = _McpUtil.obj([("result", result)])
    h.assert_eq[String]("line one\nline two", MCPTools.result_text(response))

    // No content: an explicit marker, never a blank message.
    let empty = _McpUtil.obj([("result", JSONObject())])
    h.assert_eq[String](
      "(empty MCP result)",
      MCPTools.result_text(empty))


class \nodoc\ iso _TestErrorMessage is UnitTest
  fun name(): String => "mcp/error-message"

  fun ref apply(h: TestHelper) =>
    let err = _McpUtil.obj(
      [("code", I64(-32601)); ("message", "Method not found: nope")])
    let response = _McpUtil.obj([("error", err)])
    match MCPTools.error_message(response)
    | let msg: String val =>
      h.assert_eq[String]("Method not found: nope", msg)
    | None =>
      h.fail("the error message must surface")
    end

    // A plain result carries no error.
    match MCPTools.error_message(
      _McpUtil.obj([("result", JSONObject())]))
    | let s: String val =>
      h.fail(("unexpected error message: ").add(s))
    | None =>
      None
    end