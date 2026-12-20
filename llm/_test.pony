use "json"
use "pony_test"

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    test(_TestSseBasic)
    test(_TestSseSplitChunks)
    test(_TestSseToolCalls)
    test(_TestSseMalformed)
    test(_TestSseNoDone)
    test(_TestSerializeRoundTrip)
    test(_TestEndpointBasic)
    test(_TestEndpointDefaults)
    test(_TestEndpointErrors)


primitive \nodoc\ _T
  fun bytes(s: String): Array[U8] val =>
    let a = Array[U8](s.size())
    for b in s.values() do
      a.push(b)
    end
    a.clone()

  fun byte_at(s: String box, i: USize): Array[U8] val =>
    let a = Array[U8](1)
    try
      a.push(s(i)?)
    end
    a.clone()

  fun str(v: JSONValue): String =>
    match v
    | let s: String =>
      return s
    end
    "<not a string>"

  fun field(v: JSONValue, key: String): JSONValue =>
    match v
    | let o: JSONObject =>
      try
        return o(key)?
      end
    end
    None

  fun boolean(v: JSONValue): Bool =>
    match v
    | let b: Bool =>
      return b
    end
    false


class \nodoc\ iso _TestSseBasic is UnitTest
  fun name(): String => "sse/basic"

  fun ref apply(h: TestHelper) =>
    let p = SseStreamParser
    let stream =
      "data: {\"choices\":[{\"delta\":{\"content\":\"Hel\"},\"finish_reason\":null}]}\n" +
        "data: {\"choices\":[{\"delta\":{\"content\":\"lo\"},\"finish_reason\":\"stop\"}]}\n" +
        "\n" +
        ": keep-alive comment\n" +
        "event: something\n" +
        "data: [DONE]\n"
    p.feed(_T.bytes(stream))
    h.assert_eq[String]("Hello", p.build_content())
    h.assert_eq[Bool](true, p.finished())
    h.assert_eq[USize](0, p.skipped())


class \nodoc\ iso _TestSseSplitChunks is UnitTest
  fun name(): String => "sse/split-chunks"

  fun ref apply(h: TestHelper) =>
    let p = SseStreamParser
    let stream =
      "data: {\"choices\":[{\"delta\":{\"content\":\"ab\"}}]}\n" +
        "data: {\"choices\":[{\"delta\":{\"content\":\"cd\"}}]}\n" +
        "data: [DONE]\n"
    // Feed one byte at a time: every split point must survive.
    var i: USize = 0
    while i < stream.size() do
      p.feed(_T.byte_at(stream, i))
      i = i + 1
    end
    h.assert_eq[String]("abcd", p.build_content())
    h.assert_eq[Bool](true, p.finished())


class \nodoc\ iso _TestSseToolCalls is UnitTest
  fun name(): String => "sse/tool-calls"

  fun ref apply(h: TestHelper) ? =>
    let p = SseStreamParser
    let stream =
      "data: {\"choices\":[{\"delta\":{\"content\":\"thinking\",\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"read_file\",\"arguments\":\"{\\\"x\\\":\"}}]}}]}\n" +
        "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"function\":{\"arguments\":\"1}\"}}]},\"finish_reason\":\"tool_calls\"}]}\n" +
        "data: [DONE]\n"
    p.feed(_T.bytes(stream))
    h.assert_eq[String]("thinking", p.build_content())
    let tcs = p.build_tool_calls()
    h.assert_eq[USize](1, tcs.size())
    if tcs.size() == 1 then
      let tc = tcs(0)?
      h.assert_eq[String]("c1", tc.id)
      h.assert_eq[String]("read_file", tc.name)
      h.assert_eq[String]("{\"x\":1}", tc.arguments)
    end


class \nodoc\ iso _TestSseMalformed is UnitTest
  fun name(): String => "sse/malformed"

  fun ref apply(h: TestHelper) =>
    let p = SseStreamParser
    let stream =
      "data: {not json}\n" +
        "data: {\"choices\":[{\"delta\":{\"content\":\"ok\"}}]}\n" +
        "data: [DONE]\n"
    p.feed(_T.bytes(stream))
    h.assert_eq[String]("ok", p.build_content())
    h.assert_eq[USize](1, p.skipped())


class \nodoc\ iso _TestSseNoDone is UnitTest
  fun name(): String => "sse/no-done-marker"

  fun ref apply(h: TestHelper) =>
    // Some servers end the stream without [DONE]; the content must still
    // accumulate and the turn must still be buildable.
    let p = SseStreamParser
    p.feed(_T.bytes("data: {\"choices\":[{\"delta\":{\"content\":\"x\"}}]}\n"))
    h.assert_eq[String]("x", p.build_content())
    h.assert_eq[Bool](false, p.finished())


class \nodoc\ iso _TestSerializeRoundTrip is UnitTest
  fun name(): String => "serialize/round-trip"

  fun ref apply(h: TestHelper) ? =>
    let msgs = recover val
      let m = Array[ChatMessage]
      m.push(SystemMessage("sys"))
      m.push(UserMessage("hi"))
      m.push(
        AssistantMessage(
          None,
          recover val
            [as LlmToolCall: LlmToolCall("c1", "read_file", "{}")]
          end))
      m.push(ToolMessage("c1", "the result"))
      m
    end

    let body: String val =
      Serialize.request_body("test-model", msgs, ToolSchemas.all())
    match JSONParser.parse(body)
    | let v: JSONValue =>
      match v
      | let obj: JSONObject =>
        h.assert_eq[String]("test-model", _T.str(_T.field(obj, "model")))
        h.assert_eq[Bool](true, _T.boolean(_T.field(obj, "stream")))
        match _T.field(obj, "messages")
        | let arr: JSONArray =>
          h.assert_eq[USize](4, arr.size())
          h.assert_eq[String](
            "system", _T.str(_T.field(arr(0)?, "role")))
          h.assert_eq[String](
            "hi", _T.str(_T.field(arr(1)?, "content")))
          match _T.field(arr(2)?, "tool_calls")
          | let tcs: JSONArray =>
            h.assert_eq[USize](1, tcs.size())
            h.assert_eq[String](
              "read_file",
              _T.str(
                _T.field(_T.field(tcs(0)?, "function"), "name")))
          end
          h.assert_eq[String](
            "tool", _T.str(_T.field(arr(3)?, "role")))
          h.assert_eq[String](
            "c1", _T.str(_T.field(arr(3)?, "tool_call_id")))
        end
      end
    | let _: JSONParseError =>
      h.fail("request body is not valid JSON")
    end


class \nodoc\ iso _TestEndpointBasic is UnitTest
  fun name(): String => "endpoint/basic"

  fun ref apply(h: TestHelper) =>
    match EndpointParser.parse("http://localhost:11434/v1")
    | let e: LlmEndpoint =>
      h.assert_eq[String]("localhost", e.host)
      h.assert_eq[String]("11434", e.port)
      h.assert_eq[String]("/v1", e.path)
      h.assert_eq[Bool](false, e.https)
    | let err: String =>
      h.fail("unexpected error: " + err)
    end


class \nodoc\ iso _TestEndpointDefaults is UnitTest
  fun name(): String => "endpoint/defaults"

  fun ref apply(h: TestHelper) =>
    match EndpointParser.parse("https://api.example.com/v1/")
    | let e: LlmEndpoint =>
      h.assert_eq[String]("api.example.com", e.host)
      h.assert_eq[String]("443", e.port)
      h.assert_eq[String]("/v1", e.path)
      h.assert_eq[Bool](true, e.https)
    | let err: String =>
      h.fail("unexpected error: " + err)
    end

    match EndpointParser.parse("http://example.com")
    | let e: LlmEndpoint =>
      h.assert_eq[String]("80", e.port)
      h.assert_eq[String]("", e.path)
    | let err: String =>
      h.fail("unexpected error: " + err)
    end


class \nodoc\ iso _TestEndpointErrors is UnitTest
  fun name(): String => "endpoint/errors"

  fun ref apply(h: TestHelper) =>
    let bad_urls =
      ["ftp://host"; "localhost:11434"; "http:///v1"; "http://host:abc/"]
    for bad in bad_urls.values() do
      match EndpointParser.parse(bad)
      | let _: LlmEndpoint =>
        h.fail(("expected an error for: ").add(bad))
      | let _: String =>
        None
      end
    end
