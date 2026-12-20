use "json"

primitive SystemRole
primitive UserRole
primitive AssistantRole
primitive ToolRole

type Role is (SystemRole | UserRole | AssistantRole | ToolRole)

class val LlmToolCall
  """
  A tool invocation: call id, function name, and the complete JSON
  arguments (assembled from the stream's fragments).
  """
  let id: String val
  let name: String val
  let arguments: String val

  new val create(
    id': String val,
    name': String val,
    arguments': String val)
    =>
    id = id'
    name = name'
    arguments = arguments'


class val SystemMessage
  let text: String val

  new val create(text': String val) =>
    text = text'


class val UserMessage
  let text: String val

  new val create(text': String val) =>
    text = text'


class val AssistantMessage
  """
  A model turn. Text is None when the turn only carries tool calls.
  """
  let text: (String val | None)
  let tool_calls: Array[LlmToolCall] val

  new val create(
    text': (String val | None),
    tool_calls': Array[LlmToolCall] val = recover val
      Array[LlmToolCall]
    end)
    =>
    text = text'
    tool_calls = tool_calls'


class val ToolMessage
  """
  The result of a tool invocation, fed back to the model. Errors are
  reported as content text; the wire format has no error flag.
  """
  let tool_call_id: String val
  let content: String val

  new val create(tool_call_id': String val, content': String val) =>
    tool_call_id = tool_call_id'
    content = content'


type ChatMessage is
  ( SystemMessage | UserMessage | AssistantMessage | ToolMessage )


primitive Serialize
  """
  JSON serialization for the OpenAI-compatible wire format.
  """

  fun request_body(
    model: String val,
    messages: Array[ChatMessage] val,
    tools: JSONArray val)
    : String iso^
    =>
    """
    The request body for a streaming chat completion, with the tool
    schemas the model may call.
    """
    var arr = JSONArray()
    for m in messages.values() do
      arr = arr.push(message(m))
    end
    let obj = JSONObject
      .update("model", model)
      .update("messages", arr)
      .update("stream", Bool(true))
      .update("tools", tools)
    JSONPrinter.print(obj)

  fun message(m: ChatMessage): JSONObject val =>
    match m
    | let s: SystemMessage =>
      JSONObject.update("role", "system").update("content", s.text)
    | let u: UserMessage =>
      JSONObject.update("role", "user").update("content", u.text)
    | let a: AssistantMessage =>
      var obj = JSONObject.update("role", "assistant")
      match a.text
      | let t: String val =>
        obj = obj.update("content", t)
      | None =>
        obj = obj.update("content", None)
      end
      if a.tool_calls.size() > 0 then
        var arr = JSONArray()
        for tc in a.tool_calls.values() do
          arr = arr.push(tool_call(tc))
        end
        obj = obj.update("tool_calls", arr)
      end
      obj
    | let t: ToolMessage =>
      JSONObject
        .update("role", "tool")
        .update("tool_call_id", t.tool_call_id)
        .update("content", t.content)
    end

  fun tool_call(tc: LlmToolCall): JSONObject val =>
    JSONObject
      .update("id", tc.id)
      .update("type", "function")
      .update(
        "function",
        JSONObject
          .update("name", tc.name)
          .update("arguments", tc.arguments))
