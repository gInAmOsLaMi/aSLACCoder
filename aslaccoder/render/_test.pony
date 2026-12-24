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
    test(_TestTextAnsiTruncate)
    test(_TestCivilTime)
    test(_TestDeckCompose)
    test(_TestDeckSmall)
    test(_TestDeckAscii)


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

  fun one_line(line: String val): Array[String val] val =>
    recover val
      let a = Array[String val]
      a.push(line)
      a
    end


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


primitive \nodoc\ _Rows
  fun of(screen: String box): Array[String val] val =>
    let out = Array[String val]
    var pos: USize = 0
    var done = false
    while not done do
      let nl: (ISize | None) =
        try
          screen.find("\n", pos.isize())?
        end
      match nl
      | let n: ISize =>
        let row = String
        row.append(screen.substring(pos.isize(), n))
        if (row.size() > 0) and (_byte(row, row.size() - 1) == 0x0D) then
          row.truncate(row.size() - 1)
        end
        out.push(row.clone())
        pos = (n + 1).usize()
      | None =>
        done = true
      end
    end
    out.clone()

  fun _byte(s: String box, i: USize): U8 =>
    try
      s(i)?
    else
      0
    end


class \nodoc\ iso _TestTextAnsiTruncate is UnitTest
  fun name(): String => "text/ansi-truncate"

  fun ref apply(h: TestHelper) =>
    let s = "abc\x1b[90mdef\x1b[0m"
    h.assert_eq[USize](6, Text.display_w(s))
    // Sequences take no columns: width 3 keeps exactly "abc".
    h.assert_eq[String]("abc", Text.truncate(s, 3).clone())
    // A sequence after the cut is dropped, not carried.
    h.assert_eq[String]("ab", Text.truncate("ab\x1b[0m", 2).clone())
    // rest skips sequences before the boundary...
    h.assert_eq[String]("cd", Text.rest("ab\x1b[90mcd", 2).clone())
    // ...and carries sequences starting inside the rest.
    h.assert_eq[USize](
      4,
      Text.display_w(Text.rest("abcd\x1b[90mef", 2)))
    h.assert_eq[Bool](
      true,
      Text.rest("abcd\x1b[90mef", 2).contains("\x1b[90m"))
    // Plain text is unaffected.
    h.assert_eq[String]("hel", Text.truncate("hello", 3).clone())
    h.assert_eq[String]("lo", Text.rest("hello", 3).clone())


class \nodoc\ iso _TestCivilTime is UnitTest
  fun name(): String => "civil/time"

  fun ref apply(h: TestHelper) =>
    // Anchors: 2026-01-01 00:00 UTC = 1767225600; the box runs UTC.
    h.assert_eq[I64](
      1767225600,
      Civil.epoch_from_ymd_hms(2026, 1, 1, 0, 0, 0))
    h.assert_eq[I64](
      1797768000,
      Civil.epoch_from_ymd_hms(2026, 12, 20, 12, 0, 0))
    // Leap day.
    h.assert_eq[I64](
      1709164800,
      Civil.epoch_from_ymd_hms(2024, 2, 29, 0, 0, 0))

    match Civil.parse_log_time("2026-12-19 22:29:59")
    | let e: I64 => h.assert_eq[I64](1797719399, e)
    | None => h.fail("parse_log_time: None")
    end
    match Civil.parse_iso8601("2026-12-20T11:20:00Z")
    | let e: I64 => h.assert_eq[I64](1797765600, e)
    | None => h.fail("parse_iso8601: None")
    end
    // Fractional part tolerated.
    match Civil.parse_iso8601("2026-12-20T11:20:00.123Z")
    | let e: I64 => h.assert_eq[I64](1797765600, e)
    | None => h.fail("parse_iso8601 fraction: None")
    end

    // Malformed input yields None, never a wrong epoch.
    match Civil.parse_log_time("not a timestamp")
    | None => None
    | let e: I64 => h.fail("parse_log_time accepted garbage")
    end
    match Civil.parse_iso8601("2026-13-20T00:00:00Z")
    | None => None
    | let _: I64 => h.fail("month 13 accepted")
    end
    match Civil.parse_iso8601("2026-12-20T25:00:00Z")
    | None => None
    | let _: I64 => h.fail("hour 25 accepted")
    end
    match Civil.parse_iso8601("2026-12-20T11:20:00")
    | None => None
    | let _: I64 => h.fail("missing Z accepted")
    end

    // Age text.
    h.assert_eq[String]("1s", Civil.age_text(1000, 999))
    h.assert_eq[String]("16m", Civil.age_text(1000, 40))
    h.assert_eq[String]("2h", Civil.age_text(8200, 1000))
    h.assert_eq[String]("2d", Civil.age_text(173800, 1000))
    h.assert_eq[String]("0s", Civil.age_text(1000, 2000))


class \nodoc\ iso _TestDeckCompose is UnitTest
  fun name(): String => "deck/compose"

  fun ref apply(h: TestHelper) =>
    let header: Array[String val] val =
      recover val
        let a = Array[String val]
        a.push("banner1")
        a.push("banner2")
        a.push("info")
        a
      end
    let panels: Array[PanelContent] val =
      recover val
        let a = Array[PanelContent]
        a.push(
          PanelContent(
            "RIDERS",
            "cap 2/2",
            recover val
              let x = Array[String val]
              x.push("r1")
              x.push("r2")
              x
            end))
        a.push(
          PanelContent(
            "CI",
            None,
            recover val
              let x = Array[String val]
              x.push("c1")
              x
            end))
        a.push(
          PanelContent(
            "WATCHDOGS",
            None,
            recover val
              let x = Array[String val]
              x.push("w1")
              x.push("w2")
              x.push("w3")
              x
            end))
        a.push(
          PanelContent(
            "QUEUE",
            None,
            recover val
              let x = Array[String val]
              x.push("q1")
              x
            end))
        a
      end

    let screen: String val =
      Deck.compose(header, panels, "budget", "cmd", 3, 24, 80).clone()

    // Content.
    h.assert_eq[Bool](true, screen.contains("RIDERS"))
    h.assert_eq[Bool](true, screen.contains("cap 2/2"))
    h.assert_eq[Bool](true, screen.contains("r1"))
    h.assert_eq[Bool](true, screen.contains("w3"))
    h.assert_eq[Bool](true, screen.contains("budget"))
    h.assert_eq[Bool](true, screen.contains("> cmd"))
    h.assert_eq[Bool](true, screen.contains("info"))

    // Geometry: exactly 24 rows, every row exactly 80 display columns.
    let rows = _Rows.of(screen)
    h.assert_eq[USize](24, rows.size())
    var bad: USize = 0
    for row in rows.values() do
      let w = Text.display_w(row)
      if w != 80 then
        bad = bad + 1
      end
    end
    h.assert_eq[USize](0, bad)


class \nodoc\ iso _TestDeckSmall is UnitTest
  fun name(): String => "deck/small-terminal"

  fun ref apply(h: TestHelper) =>
    let header: Array[String val] val =
      recover val Array[String val] end
    let panels: Array[PanelContent] val =
      recover val Array[PanelContent] end
    // Too small for the grid: an empty screen, not a broken box.
    let screen: String val =
      Deck.compose(header, panels, "b", "", 0, 8, 30).clone()
    h.assert_eq[USize](0, Text.display_w(screen))


class \nodoc\ iso _TestDeckAscii is UnitTest
  fun name(): String => "deck/ascii-mode"

  fun ref apply(h: TestHelper) =>
    let header: Array[String val] val =
      recover val
        let a = Array[String val]
        a.push("info")
        a
      end
    let panels: Array[PanelContent] val =
      recover val
        let a = Array[PanelContent]
        a.push(PanelContent("RIDERS", None, _Util.one_line("r1")))
        a.push(PanelContent("CI", None, _Util.one_line("c1")))
        a.push(PanelContent("WATCHDOGS", None, _Util.one_line("w1")))
        a.push(PanelContent("QUEUE", None, _Util.one_line("q1")))
        a
      end

    let screen: String val =
      Deck.compose(header, panels, "budget", "cmd", 0, 24, 80, true).clone()

    // ASCII boxes only — no Unicode box glyphs anywhere.
    h.assert_eq[Bool](true, screen.contains("+"))
    h.assert_eq[Bool](true, screen.contains("|"))
    h.assert_eq[Bool](true, screen.contains("-"))
    h.assert_eq[Bool](false, screen.contains("─"))
    h.assert_eq[Bool](false, screen.contains("│"))
    h.assert_eq[Bool](false, screen.contains("┌"))

    // Content still lands.
    h.assert_eq[Bool](true, screen.contains("RIDERS"))
    h.assert_eq[Bool](true, screen.contains("w1"))
    h.assert_eq[Bool](true, screen.contains("budget"))
    h.assert_eq[Bool](true, screen.contains("> cmd"))

    // Geometry: exactly 24 rows, every row exactly 80 display columns.
    let rows = _Rows.of(screen)
    h.assert_eq[USize](24, rows.size())
    var bad: USize = 0
    for row in rows.values() do
      let w = Text.display_w(row)
      if w != 80 then
        bad = bad + 1
      end
    end
    h.assert_eq[USize](0, bad)
