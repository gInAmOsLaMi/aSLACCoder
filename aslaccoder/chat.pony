"""
Conversation message types.

Messages cross actor boundaries, so they are val: immutable after
construction. Each role carries a different payload, so each role has its
own type rather than one stringly-typed message.
"""

class val ToolCallRequest
  """
  A tool invocation requested by the model. `arguments` is the raw JSON
  object the model produced.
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
  let tool_calls: Array[ToolCallRequest] val

  new val create(
    text': (String val | None),
    tool_calls': Array[ToolCallRequest] val = recover val
      Array[ToolCallRequest]
    end)
    =>
    text = text'
    tool_calls = tool_calls'


class val ToolResultMessage
  let tool_call_id: String val
  let name: String val
  let content: String val
  let is_error: Bool

  new val create(
    tool_call_id': String val,
    name': String val,
    content': String val,
    is_error': Bool)
    =>
    tool_call_id = tool_call_id'
    name = name'
    content = content'
    is_error = is_error'


type ChatMessage is
  ( SystemMessage
  | UserMessage
  | AssistantMessage
  | ToolResultMessage )
