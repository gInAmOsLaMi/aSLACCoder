use "pony_test"

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    test(_TestCodecRoundTrip)
    test(_TestCodecGarbage)
    test(_TestImportExtract)


class \nodoc\ iso _TestCodecRoundTrip is UnitTest
  fun name(): String => "sessions/codec-round-trip"

  fun ref apply(h: TestHelper) =>
    let calls: Array[(String val, String val, String val)] val =
      recover val
        let a = Array[(String val, String val, String val)]
        a.push(("call_1", "read_file", "{\"path\":\"notes.txt\"}"))
        a.push(("call_2", "run_command", "{\"command\":\"echo 'hi'\"}"))
        a
      end
    let encoded = SessionCodec.encode(calls)
    // The encoded form is a JSON array of the three fields.
    h.assert_true(encoded.contains("\"call_1\""))
    h.assert_true(encoded.contains("\"read_file\""))

    let decoded = SessionCodec.decode(encoded)
    h.assert_eq[USize](2, decoded.size())
    // Re-encoding the decode must reproduce the exact bytes.
    h.assert_eq[String](encoded, SessionCodec.encode(decoded))

    // Fields survive intact, quotes and all.
    let first = try
      decoded(0)?
    else
      h.fail("decoded list is empty")
      ("", "", "")
    end
    h.assert_eq[String]("call_1", first._1)
    h.assert_eq[String]("read_file", first._2)
    h.assert_eq[String]("{\"path\":\"notes.txt\"}", first._3)


class \nodoc\ iso _TestCodecGarbage is UnitTest
  fun name(): String => "sessions/codec-garbage"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[USize](0, SessionCodec.decode("not json").size())
    h.assert_eq[USize](0, SessionCodec.decode("{}").size())
    h.assert_eq[USize](0, SessionCodec.decode("[1, 2]").size())
    // An entry missing a field is skipped, not fatal.
    h.assert_eq[USize](
      0,
      SessionCodec.decode("[{\"id\":\"x\"}]").size())
    // An empty list round-trips as an empty list.
    h.assert_eq[USize](0, SessionCodec.decode(
      SessionCodec.encode(
        recover val Array[(String val, String val, String val)] end)).size())

class \nodoc\ iso _TestImportExtract is UnitTest
  fun name(): String => "sessions/import-extract"

  fun ref apply(h: TestHelper) ? =>
    // The v2 shape: {info, messages}. User text and the assistant's
    // spoken text come over; tool parts and other message types do not.
    let v2 =
      "{" +
      "\"info\": {" +
        "\"id\": \"ses_test1\"," +
        "\"location\": {\"directory\": \"/home/x/proj\"}," +
        "\"model\": {\"id\": \"test-model\"}," +
        "\"time\": {\"created\": 1700000000000}" +
      "}," +
      "\"messages\": [" +
        "{\"type\": \"user\", \"text\": \"hello\"}," +
        "{\"type\": \"assistant\", \"content\": [" +
          "{\"type\": \"text\", \"text\": \"hi there\"}," +
          "{\"type\": \"tool\", \"name\": \"shell\", \"state\": {\"status\": \"completed\"}}" +
        "]}," +
        "{\"type\": \"assistant\", \"content\": [" +
          "{\"type\": \"tool\", \"name\": \"read\", \"state\": {}}" +
        "]}," +
        "{\"type\": \"idle\", \"text\": \"ignored\"}," +
        "{\"type\": \"compaction\", \"content\": [" +
          "{\"type\": \"text\", \"text\": \"summary skipped\"}" +
        "]}" +
      "]" +
      "}"
    match OpencodeImport.extract(v2, "session-test1.json")
    | let s: ImportedSession =>
      h.assert_eq[String]("ses_test1", s.session_id)
      h.assert_eq[String]("/home/x/proj", s.workspace)
      h.assert_eq[String]("test-model", s.model)
      h.assert_eq[U64](1700000000000, s.created_ms)
      // Two messages survive: the user line and the assistant's text.
      h.assert_eq[USize](2, s.messages.size())
      h.assert_eq[String]("user", s.messages(0)?._1)
      h.assert_eq[String]("hello", s.messages(0)?._2)
      h.assert_eq[String]("assistant", s.messages(1)?._1)
      h.assert_eq[String]("hi there", s.messages(1)?._2)
    | let err: String =>
      h.fail(("v2 extract failed: ").add(err))
    end

    // A bare message array: no info wrapper, id falls back to the file.
    let bare =
      "[" +
        "{\"type\": \"user\", \"text\": \"hi\"}," +
        "{\"type\": \"assistant\", \"content\": [" +
          "{\"type\": \"text\", \"text\": \"yo\"}" +
        "]}" +
      "]"
    match OpencodeImport.extract(bare, "session-abc123.json")
    | let s: ImportedSession =>
      h.assert_eq[String]("session-abc123", s.session_id)
      h.assert_eq[USize](2, s.messages.size())
    | let err: String =>
      h.fail(("bare extract failed: ").add(err))
    end

    // Tolerant field names: role/content aliases.
    let aliased =
      "{\"info\": {\"id\": \"ses_alias\"}, " +
      "\"messages\": [" +
        "{\"role\": \"user\", \"text\": \"x\"}," +
        "{\"role\": \"assistant\", \"content\": [" +
          "{\"type\": \"text\", \"text\": \"y\"}" +
        "]}" +
      "]}"
    match OpencodeImport.extract(aliased, "session-alias.json")
    | let s: ImportedSession =>
      h.assert_eq[String]("ses_alias", s.session_id)
      h.assert_eq[USize](2, s.messages.size())
      h.assert_eq[String]("y", s.messages(1)?._2)
    | let err: String =>
      h.fail(("aliased extract failed: ").add(err))
    end

    // Broken JSON is an error, not a crash.
    match OpencodeImport.extract("not json {", "session-bad.json")
    | let _: ImportedSession =>
      h.fail("broken JSON must not import")
    | let err: String =>
      h.assert_true(err.contains("JSON"))
    end

    // An empty message list imports as an empty session, not an error.
    match OpencodeImport.extract(
      "{\"info\": {\"id\": \"ses_empty\"}, \"messages\": []}",
      "session-empty.json")
    | let s: ImportedSession =>
      h.assert_eq[USize](0, s.messages.size())
    | let err: String =>
      h.fail(("empty extract failed: ").add(err))
    end
