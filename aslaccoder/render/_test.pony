use "pony_test"

actor \nodoc\ Main is TestList
  new create(env: Env) =>
    PonyTest(env, this)

  new make() =>
    None

  fun tag tests(test: PonyTest) =>
    test(_TestTextTruncate)
    test(_TestTextTake)
    test(_TestWrapBasic)
    test(_TestWrapNewlines)
    test(_TestWrapHardSplit)
    test(_TestWrapUTF8)
    test(_TestWrapEmpty)
    test(_TestInputLineEditing)
    test(_TestInputLineHistory)
    test(_TestRenderScreen)


primitive \nodoc\ _Util
  fun join(lines: Array[String ref]): String =>
    var s: String ref = String
    var first = true
    for l in lines.values() do
      if not first then
        s.push('\n')
      end
      s.append(l)
      first = false
    end
    s.clone()


class \nodoc\ iso _TestTextTruncate is UnitTest
  fun name(): String => "text/truncate"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[String]("hél", Text.truncate("héllo", 3))
    h.assert_eq[String]("abc", Text.truncate("abc", 10))
    h.assert_eq[String]("", Text.truncate("abc", 0))


class \nodoc\ iso _TestTextTake is UnitTest
  fun name(): String => "text/first-rest"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[String]("hé", Text.first("héllo", 2))
    h.assert_eq[String]("llo", Text.rest("héllo", 2))
    h.assert_eq[String]("", Text.first("ab", 0))
    h.assert_eq[String]("ab", Text.rest("ab", 0))
    h.assert_eq[String]("ab", Text.first("ab", 10))
    h.assert_eq[String]("", Text.rest("ab", 10))


class \nodoc\ iso _TestWrapBasic is UnitTest
  fun name(): String => "wrap/basic"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[String]("aaa bbb\nccc", _Util.join(Wrap.lines("aaa bbb ccc", 7)))
    h.assert_eq[String]("a b c", _Util.join(Wrap.lines("a b c", 10)))


class \nodoc\ iso _TestWrapNewlines is UnitTest
  fun name(): String => "wrap/newlines"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[String]("a\n\nb", _Util.join(Wrap.lines("a\n\nb", 10)))
    h.assert_eq[String]("abc", _Util.join(Wrap.lines("abc\n", 10)))


class \nodoc\ iso _TestWrapHardSplit is UnitTest
  fun name(): String => "wrap/hard-split"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[String]("abc\ndef\ngh", _Util.join(Wrap.lines("abcdefgh", 3)))


class \nodoc\ iso _TestWrapUTF8 is UnitTest
  fun name(): String => "wrap/utf8"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[String]("héllo\nwörld", _Util.join(Wrap.lines("héllo wörld", 6)))


class \nodoc\ iso _TestWrapEmpty is UnitTest
  fun name(): String => "wrap/empty"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[USize](0, Wrap.lines("", 10).size())
    h.assert_eq[USize](0, Wrap.lines("   ", 10).size())


class \nodoc\ iso _TestInputLineEditing is UnitTest
  fun name(): String => "input/editing"

  fun ref apply(h: TestHelper) =>
    let line = InputLine
    for b in "abc".values() do
      line.insert(b.u32())
    end
    h.assert_eq[String]("abc", line.text())
    h.assert_eq[USize](3, line.cursor())

    line.move_home()
    h.assert_eq[USize](0, line.cursor())
    line.move_right()
    line.insert('X')
    h.assert_eq[String]("aXbc", line.text())

    line.move_home()
    line.backspace()
    h.assert_eq[String]("aXbc", line.text())

    line.move_end()
    line.backspace()
    h.assert_eq[String]("aXb", line.text())

    h.assert_eq[String]("aXb", line.submit())
    h.assert_eq[USize](0, line.cursor())
    h.assert_eq[String]("", line.text())

    line.insert(0xE9)
    h.assert_eq[String]("é", line.text())


class \nodoc\ iso _TestInputLineHistory is UnitTest
  fun name(): String => "input/history"

  fun ref apply(h: TestHelper) =>
    let line = InputLine
    line.insert('a')
    line.submit()
    line.insert('b')
    line.submit()

    h.assert_eq[Bool](true, line.history_prev())
    h.assert_eq[String]("b", line.text())
    h.assert_eq[USize](1, line.cursor())

    h.assert_eq[Bool](true, line.history_prev())
    h.assert_eq[String]("a", line.text())

    h.assert_eq[Bool](false, line.history_prev())
    h.assert_eq[String]("a", line.text())

    h.assert_eq[Bool](true, line.history_next())
    h.assert_eq[String]("b", line.text())

    h.assert_eq[Bool](true, line.history_next())
    h.assert_eq[String]("", line.text())

    h.assert_eq[Bool](false, line.history_next())


class \nodoc\ iso _TestRenderScreen is UnitTest
  fun name(): String => "render/screen"

  fun ref apply(h: TestHelper) =>
    let items = Array[RenderItem]
    items.push(RenderItem("you", "", "hello"))
    let screen = Render.screen(items, "", 0, "", 0, 6, 20, "test")
    h.assert_eq[Bool](true, screen.contains("you"))
    h.assert_eq[Bool](true, screen.contains("hello"))
    h.assert_eq[Bool](true, screen.contains("test"))
    h.assert_eq[Bool](true, screen.contains("▸"))
