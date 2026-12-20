use "pony_test"

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    test(_TestSqlQuote)
    test(_TestSqlText)
    test(_TestCodecRoundTrip)
    test(_TestCodecGarbage)


class \nodoc\ iso _TestSqlQuote is UnitTest
  fun name(): String => "sessions/sql-quote"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[String]("'abc'", Sql.quote("abc"))
    // The single quote is the only escape: doubled.
    h.assert_eq[String]("'it''s'", Sql.quote("it's"))
    h.assert_eq[String]("''''", Sql.quote("'"))
    h.assert_eq[String]("''", Sql.quote(""))
    // Backslashes stay literal (standard_conforming_strings=on).
    h.assert_eq[String]("'a\\b'", Sql.quote("a\\b"))
    // A path containing a quote character.
    h.assert_eq[String]("'/tmp/we''ird/x'", Sql.quote("/tmp/we'ird/x"))


class \nodoc\ iso _TestSqlText is UnitTest
  fun name(): String => "sessions/sql-text"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[String]("NULL", Sql.text(None))
    h.assert_eq[String]("'x'", Sql.text("x"))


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