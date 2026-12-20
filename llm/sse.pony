use "json"

class ToolCallBuilder
  """
  Accumulates the tool-call fragments of a streaming delta into one
  complete call. Fragments arrive split arbitrarily: the id and name with
  the first fragment, the arguments across many.
  """
  var _id: String ref = String
  var _name: String ref = String
  var _arguments: String ref = String

  fun ref set_id(id: String val) =>
    if _id.size() == 0 then
      _id.append(id)
    end

  fun ref set_name(name: String val) =>
    if _name.size() == 0 then
      _name.append(name)
    end

  fun ref add_arguments(fragment: String val) =>
    _arguments.append(fragment)

  fun build(): LlmToolCall val =>
    LlmToolCall(_id.clone(), _name.clone(), _arguments.clone())


class SseStreamParser
  """
  Incremental parser for OpenAI-style streaming chat completions.

  Feed body chunks as they arrive. The parser buffers partial lines, so
  chunks may split anywhere (mid-JSON, mid-line) without losing data.
  Each `data:` payload is parsed; content deltas accumulate into the
  assistant text and tool-call fragments into their builders. `data:
  [DONE]` marks the end of the stream. Unparseable data lines are
  counted in `skipped()` and otherwise ignored.
  """
  var _buf: String ref = String
  var _content: String ref = String
  var _tool_calls: Array[ToolCallBuilder] = Array[ToolCallBuilder]
  var _finished: Bool = false
  var _skipped: USize = 0

  fun content_size(): USize =>
    _content.size()

  fun content(): String box =>
    _content

  fun finished(): Bool =>
    _finished

  fun skipped(): USize =>
    _skipped

  fun build_content(): String iso^ =>
    _content.clone()

  fun build_tool_calls(): Array[LlmToolCall] val =>
    let out = Array[LlmToolCall](_tool_calls.size())
    for b in _tool_calls.values() do
      out.push(b.build())
    end
    out.clone()

  fun ref feed(chunk: Array[U8] val) =>
    _buf.append(chunk)
    while true do
      var nl: (ISize | None) = None
      try
        nl = _buf.find("\n")?
      end
      match nl
      | let n: ISize =>
        let line: String = _buf.substring(0, n)
        _buf = _buf.substring(n + 1)
        _process_line(line)
      | None =>
        return
      end
    end

  fun ref _process_line(line: String box) =>
    if line.size() == 0 then
      return
    end
    // Comment lines start with ':'; everything else must be a data line.
    try
      if line(0)? == 0x3A then
        return
      end
    else
      return
    end
    var is_data = false
    try
      is_data = line.find("data:")? == 0
    end
    if not is_data then
      return
    end

    var payload_start: USize = 5
    try
      if (line.size() > 5) and (line(5)? == 0x20) then
        payload_start = 6
      end
    end

    var payload: String ref =
      line.substring(payload_start.isize(), line.size().isize())
    payload.strip()

    if payload == "[DONE]" then
      _finished = true
      return
    end

    match JSONParser.parse(payload.clone())
    | let v: JSONValue =>
      _handle_value(v)
    | let _: JSONParseError =>
      _skipped = _skipped + 1
    end

  fun ref _handle_value(v: JSONValue) =>
    match v
    | let obj: JSONObject =>
      try
        match obj("choices")?
        | let arr: JSONArray =>
          if arr.size() > 0 then
            match arr(0)?
            | let choice: JSONObject =>
              _handle_delta(choice)
            end
          end
        end
      end
    end

  fun ref _handle_delta(choice: JSONObject) =>
    try
      match choice("delta")?
      | let delta: JSONObject =>
        if delta.contains("content") then
          match delta("content")?
          | let s: String =>
            if s.size() > 0 then
              _content.append(s)
            end
          end
        end
        if delta.contains("tool_calls") then
          match delta("tool_calls")?
          | let arr: JSONArray =>
            for tc_v in arr.values() do
              match tc_v
              | let tc: JSONObject =>
                _handle_tool_call_delta(tc)
              end
            end
          end
        end
      end
    end

  fun ref _handle_tool_call_delta(tc: JSONObject) =>
    var index: USize = 0
    try
      match tc("index")?
      | let i: I64 =>
        if i > 0 then
          index = i.usize()
        end
      end
    end

    while _tool_calls.size() <= index do
      _tool_calls.push(ToolCallBuilder)
    end

    try
      let builder = _tool_calls(index)?
      if tc.contains("id") then
        match tc("id")?
        | let s: String =>
          builder.set_id(s)
        end
      end
      if tc.contains("function") then
        match tc("function")?
        | let fn: JSONObject =>
          if fn.contains("name") then
            match fn("name")?
            | let s: String =>
              builder.set_name(s)
            end
          end
          if fn.contains("arguments") then
            match fn("arguments")?
            | let s: String =>
              builder.add_arguments(s)
            end
          end
        end
      end
    else
      _Unreachable()
    end
