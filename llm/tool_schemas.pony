use "json"

primitive ToolNames
  """
  The tool names on the wire. ToolRunner dispatches on these; the agent
  decides confirmation from them.
  """
  fun read_file(): String val => "read_file"
  fun write_file(): String val => "write_file"
  fun edit_file(): String val => "edit_file"
  fun list_dir(): String val => "list_dir"
  fun search(): String val => "search"
  fun run_command(): String val => "run_command"

  /// Tools that change state and therefore require confirmation.
  fun mutating(name: String val): Bool =>
    (name == write_file())
      or (name == edit_file())
      or (name == run_command())


primitive ToolSchemas
  """
  OpenAI-style function schemas for the tools aSLACCoder exposes. These
  travel with every request so the model knows what it can call.
  """
  fun all(): JSONArray val =>
    var out = JSONArray()
    out = out.push(
      _schema(
        ToolNames.read_file(),
        "Read a text file from the workspace. Returns the file content; files larger than 64KB are truncated.",
        _params(
          [as (String, JSONObject): ("path", _str("File path, relative to the workspace"))],
          ["path"])))
    out = out.push(
      _schema(
        ToolNames.write_file(),
        "Create or overwrite a file in the workspace with the given content.",
        _params(
          [as (String, JSONObject): ("path", _str("File path, relative to the workspace")); ("content", _str("The full file content to write"))],
          ["path"; "content"])))
    out = out.push(
      _schema(
        ToolNames.edit_file(),
        "Replace an exact string in a workspace file. old_string must occur exactly once.",
        _params(
          [as (String, JSONObject): ("path", _str("File path, relative to the workspace")); ("old_string", _str("The exact text to replace")); ("new_string", _str("The replacement text"))],
          ["path"; "old_string"; "new_string"])))
    out = out.push(
      _schema(
        ToolNames.list_dir(),
        "List the entries of a workspace directory. Defaults to the workspace root.",
        _params(
          [as (String, JSONObject): ("path", _str("Directory path, relative to the workspace (optional)"))],
          recover val Array[String] end)))
    out = out.push(
      _schema(
        ToolNames.search(),
        "Recursively search workspace files for a pattern. Returns matching lines as path:line: text. Defaults to the workspace root.",
        _params(
          [as (String, JSONObject): ("pattern", _str("Text to search for")); ("path", _str("Directory to search in, relative to the workspace (optional)"))],
          ["pattern"])))
    out = out.push(
      _schema(
        ToolNames.run_command(),
        "Run a shell command in the workspace directory via /bin/sh -c. Returns stdout, stderr, and the exit code. Long-running output is truncated.",
        _params(
          [as (String, JSONObject): ("command", _str("The shell command to run"))],
          ["command"])))
    out

  fun _schema(
    name: String val,
    desc: String val,
    params: JSONObject val)
    : JSONObject val
    =>
    JSONObject
      .update("type", "function")
      .update(
        "function",
        JSONObject
          .update("name", name)
          .update("description", desc)
          .update("parameters", params))

  fun _params(
    props: Array[(String, JSONObject)] val,
    required: Array[String] val)
    : JSONObject val
    =>
    var props_obj = JSONObject()
    for entry in props.values() do
      props_obj = props_obj.update(entry._1, entry._2)
    end
    var req_arr = JSONArray()
    for r in required.values() do
      req_arr = req_arr.push(r)
    end
    JSONObject
      .update("type", "object")
      .update("properties", props_obj)
      .update("required", req_arr)

  fun _str(desc: String val): JSONObject val =>
    JSONObject.update("type", "string").update("description", desc)
