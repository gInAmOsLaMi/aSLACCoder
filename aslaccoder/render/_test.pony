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
    test(_TestDisplayW)
    test(_TestPanelLines)
    test(_TestPanelCell)
    test(_TestScreenWithPanel)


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


class \nodoc\ iso _TestDisplayW is UnitTest
  fun name(): String => "text/display-width"

  fun ref apply(h: TestHelper) =>
    h.assert_eq[USize](5, Text.display_w("hello"))
    // ANSI SGR sequences take no columns on screen.
    h.assert_eq[USize](5, Text.display_w("\x1b[32mhello\x1b[0m"))
    // Multi-byte codepoints count once.
    h.assert_eq[USize](5, Text.display_w("h\u00e9llo"))
    h.assert_eq[USize](0, Text.display_w(""))


class \nodoc\ iso _TestPanelLines is UnitTest
  fun name(): String => "panel/lines"

  fun ref apply(h: TestHelper) ? =>
    let files: Array[(String val, Bool)] = Array[(String val, Bool)]
    files.push(("notes.txt", true))
    files.push(("src/main.pony", false))
    files.push(("src/lib/util.pony", true))
    // A path touched twice shows once.
    files.push(("src/main.pony", false))
    files.push(("README.md", false))

    let lines = Panel.lines(files)
    // README.md, notes.txt, src/, src/lib/, src/lib/util.pony,
    // src/main.pony — alphabetical, folders ahead of their contents.
    h.assert_eq[USize](6, lines.size())
    h.assert_eq[USize](0, lines(0)?.indent)
    h.assert_eq[String]("README.md", lines(0)?.text)
    h.assert_eq[U8](2, lines(0)?.kind)
    h.assert_eq[String]("notes.txt", lines(1)?.text)
    h.assert_eq[U8](1, lines(1)?.kind)
    h.assert_eq[String]("src", lines(2)?.text)
    h.assert_eq[U8](0, lines(2)?.kind)
    h.assert_eq[USize](1, lines(3)?.indent)
    h.assert_eq[String]("lib", lines(3)?.text)
    h.assert_eq[USize](2, lines(4)?.indent)
    h.assert_eq[String]("util.pony", lines(4)?.text)
    h.assert_eq[USize](1, lines(5)?.indent)
    h.assert_eq[String]("main.pony", lines(5)?.text)
    h.assert_eq[U8](2, lines(5)?.kind)

    // Empty and invalid input yield an empty panel.
    h.assert_eq[USize](0, Panel.lines(Array[(String val, Bool)]).size())
    let odd: Array[(String val, Bool)] = Array[(String val, Bool)]
    odd.push(("", true))
    h.assert_eq[USize](0, Panel.lines(odd).size())


class \nodoc\ iso _TestPanelCell is UnitTest
  fun name(): String => "panel/cell"

  fun ref apply(h: TestHelper) =>
    let files: Array[(String val, Bool)] = Array[(String val, Bool)]
    files.push(("a/b.txt", true))
    let tree = Panel.lines(files)
    let rows = Panel.cell(tree, 20, 6)
    // Header + rule + folder + file, padded up to the height.
    h.assert_eq[USize](6, rows.size())

    var header_ok = false
    var plus_ok = false
    var rule_ok = false
    var i: USize = 0
    for r in rows.values() do
      if (i == 0) and r.contains("agent files") then
        header_ok = true
      end
      if (i == 1) and r.contains("────") then
        rule_ok = true
      end
      if r.contains("+") then
        plus_ok = true
      end
      i = i + 1
    end
    h.assert_eq[Bool](true, header_ok)
    h.assert_eq[Bool](true, rule_ok)
    h.assert_eq[Bool](true, plus_ok)

    // A tree taller than the panel is cut at the bottom.
    let many: Array[(String val, Bool)] = Array[(String val, Bool)]
    var n: USize = 0
    while n < 10 do
      many.push(("f" + n.string() + ".txt", true))
      n = n + 1
    end
    let cut = Panel.cell(Panel.lines(many), 20, 4)
    h.assert_eq[USize](4, cut.size())


class \nodoc\ iso _TestScreenWithPanel is UnitTest
  fun name(): String => "render/screen-with-panel"

  fun ref apply(h: TestHelper) =>
    let items = Array[RenderItem]
    items.push(RenderItem("you", "", "hello"))
    let files: Array[(String val, Bool)] = Array[(String val, Bool)]
    files.push(("notes.txt", true))
    let tree = Panel.lines(files)

    // Wide terminal with files: the separator column appears and the
    // panel content is present.
    let wide = Render.screen_with_panel(
      items, "", 0, "", 0, 10, 100, "test", tree)
    h.assert_eq[Bool](true, wide.contains("│"))
    h.assert_eq[Bool](true, wide.contains("agent files"))
    h.assert_eq[Bool](true, wide.contains("notes.txt"))

    // Narrow terminal: no panel, no separator.
    let narrow = Render.screen_with_panel(
      items, "", 0, "", 0, 10, 70, "test", tree)
    h.assert_eq[Bool](false, narrow.contains("│"))

    // Wide but empty tree: also no panel.
    let empty = Render.screen_with_panel(
      items, "", 0, "", 0, 10, 100, "test",
      recover val Array[PanelLine] end)
    h.assert_eq[Bool](false, empty.contains("│"))
