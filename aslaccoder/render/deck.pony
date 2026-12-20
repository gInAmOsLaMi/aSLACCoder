// The box-grid screen composer (from fleetdeck): Deck.compose draws the
// outer box, header, 2x2 panel grid, budget strip, and command line.
// Pure and deterministic; content lines may carry ANSI color — the
// width math is display-aware (see Text).

use "term"

primitive BoxSets
  """
  The box-drawing character sets: Unicode glyphs for normal terminals,
  plain ASCII for terminals that can't render them.
  """
  fun unicode(): BoxSet val =>
    BoxSet(
      "┌", "┐", "└", "┘", "├", "┤", "│", "─", "┬", "┼", "┴")

  fun ascii(): BoxSet val =>
    BoxSet("+", "+", "+", "+", "+", "+", "|", "-", "+", "+", "+")


class val BoxSet
  """
  One box-drawing character set, used by the screen composer.
  """
  let top_l: String val
  let top_r: String val
  let bot_l: String val
  let bot_r: String val
  let mid_l: String val
  let mid_r: String val
  let vert: String val
  let horiz: String val
  let t_junction: String val
  let cross: String val
  let b_junction: String val

  new val create(
    top_l': String val,
    top_r': String val,
    bot_l': String val,
    bot_r': String val,
    mid_l': String val,
    mid_r': String val,
    vert': String val,
    horiz': String val,
    t_junction': String val,
    cross': String val,
    b_junction': String val)
    =>
    top_l = top_l'
    top_r = top_r'
    bot_l = bot_l'
    bot_r = bot_r'
    mid_l = mid_l'
    mid_r = mid_r'
    vert = vert'
    horiz = horiz'
    t_junction = t_junction'
    cross = cross'
    b_junction = b_junction'

class val PanelContent
  """
  One panel of the grid: a title, an optional right-aligned meta shown
  on the title row, and the content lines.
  """
  let title: String val
  let meta: (String val | None)
  let lines: Array[String val] val

  new val create(
    title': String val,
    meta': (String val | None),
    lines': Array[String val] val)
    =>
    title = title'
    meta = meta'
    lines = lines'


primitive Deck
  """
  Composes the fleetdeck screen as one ANSI string: outer box, header
  lines, the 2x2 panel grid, the budget strip, and the command line with
  the cursor placed on it.
  """

  fun compose(
    header: Array[String val] val,
    panels: Array[PanelContent] val,
    budget: String val,
    command: String box,
    cursor_cp: USize,
    rows: USize,
    cols: USize,
    ascii: Bool = false)
    : String iso^
    =>
    // Too small for the grid: hand back an empty screen rather than a
    // broken box.
    if (rows < 10) or (cols < 40) then
      return recover String end
    end

    let boxes =
      if ascii then
        BoxSets.ascii()
      else
        BoxSets.unicode()
      end

    // Geometry: the outer box eats 2 columns; the grid row is
    // │ + left_w + │ + right_w + │ = cols.
    let inner = cols - 2
    let header_h = header.size()
    let grid_h = rows - 7 - header_h
    let ph_top = grid_h / 2
    let ph_bottom = grid_h - 1 - ph_top
    let left_w = (cols - 3) / 2
    let right_w = cols - 3 - left_w

    var out: String ref = String
    out.append(ANSI.clear())

    // Top border.
    _rule(out, cols, boxes.top_l, boxes.top_r, boxes)

    // Header.
    for h in header.values() do
      _bordered(out, h, inner, cols, boxes)
    end

    // Grid top rule.
    _grid_rule(out, left_w, right_w, boxes.t_junction, boxes)

    // Top panels: RIDERS | CI.
    var i: USize = 0
    while i < ph_top do
      try
        _grid_row(out, panels(0)?, i, panels(1)?, i, left_w, right_w, boxes)
      else
        _Unreachable()
      end
      i = i + 1
    end

    // Middle rule between the two panel rows.
    _grid_rule(out, left_w, right_w, boxes.cross, boxes)

    // Bottom panels: WATCHDOGS | QUEUE.
    var j: USize = 0
    while j < ph_bottom do
      try
        _grid_row(out, panels(2)?, j, panels(3)?, j, left_w, right_w, boxes)
      else
        _Unreachable()
      end
      j = j + 1
    end

    // Grid bottom rule.
    _grid_rule(out, left_w, right_w, boxes.b_junction, boxes)

    // Budget strip.
    _bordered(out, budget, inner, cols, boxes)

    // Command rule.
    _rule(out, cols, boxes.mid_l, boxes.mid_r, boxes)

    // Command line.
    let prompt = "> "
    let cmd_text = String
    cmd_text.append(prompt)
    cmd_text.append(Text.truncate(command, inner - 2))
    _bordered(out, cmd_text, inner, cols, boxes)

    // Bottom border.
    _rule(out, cols, boxes.bot_l, boxes.bot_r, boxes)

    // Cursor on the command line: after "> " plus the typed codepoints.
    var cursor_x = 1 + 1 + prompt.codepoints() + cursor_cp + 1
    if cursor_x > cols then
      cursor_x = cols
    end
    out.append(ANSI.cursor(cursor_x.u32(), (rows - 1).u32()))

    out.clone()

  fun _rule(
    out: String ref,
    cols: USize,
    left: String,
    right: String,
    boxes: BoxSet val)
    =>
    out.append(ANSI.grey())
    out.append(left)
    _dashes(out, cols - 2, boxes)
    out.append(right)
    out.append(ANSI.reset())
    out.append("\r\n")

  fun _grid_rule(
    out: String ref,
    left_w: USize,
    right_w: USize,
    junction: String,
    boxes: BoxSet val)
    =>
    out.append(ANSI.grey())
    out.append(boxes.mid_l)
    _dashes(out, left_w, boxes)
    out.append(junction)
    _dashes(out, right_w, boxes)
    out.append(boxes.mid_r)
    out.append(ANSI.reset())
    out.append("\r\n")

  fun _grid_row(
    out: String ref,
    left: PanelContent,
    left_row: USize,
    right: PanelContent,
    right_row: USize,
    left_w: USize,
    right_w: USize,
    boxes: BoxSet val)
    =>
    out.append(ANSI.grey())
    out.append(boxes.vert)
    out.append(ANSI.reset())
    out.append(_panel_line(left, left_row, left_w))
    out.append(ANSI.grey())
    out.append(boxes.vert)
    out.append(ANSI.reset())
    out.append(_panel_line(right, right_row, right_w))
    out.append(ANSI.grey())
    out.append(boxes.vert)
    out.append(ANSI.reset())
    out.append("\r\n")

  fun _bordered(
    out: String ref,
    text: String box,
    inner: USize,
    cols: USize,
    boxes: BoxSet val)
    =>
    out.append(ANSI.grey())
    out.append(boxes.vert)
    out.append(ANSI.reset())
    out.append(_fit(text, inner))
    out.append(ANSI.grey())
    out.append(boxes.vert)
    out.append(ANSI.reset())
    out.append("\r\n")

  fun _dashes(out: String ref, n: USize, boxes: BoxSet val) =>
    var i: USize = 0
    while i < n do
      out.append(boxes.horiz)
      i = i + 1
    end

  // One panel row: the title row (bold green title, right-aligned meta)
  // for row 0, plain content rows after it, blanks when the panel runs
  // out.
  fun _panel_line(
    panel: PanelContent,
    row: USize,
    width: USize)
    : String val
    =>
    if row == 0 then
      var line: String ref = String
      line.append(ANSI.bold())
      line.append(ANSI.green())
      line.append(panel.title)
      line.append(ANSI.reset())
      let title_w = Text.display_w(panel.title)
      match panel.meta
      | let meta: String val =>
        let meta_w = Text.display_w(meta)
        if width > (title_w + meta_w + 1) then
          line.append(_spaces(width - title_w - meta_w - 1))
          line.append(meta)
          line.push(' ')
        elseif width > title_w then
          // Too narrow for the meta: title only.
          line.append(_spaces(width - title_w))
        end
      | None =>
        if width > title_w then
          line.append(_spaces(width - title_w))
        end
      end
      line.clone()
    else
      let content_i = row - 1
      if content_i < panel.lines.size() then
        try
          _fit(panel.lines(content_i)?, width)
        else
          _spaces(width)
        end
      else
        _spaces(width)
      end
    end

  // Truncate to width and pad with spaces to exactly width.
  fun _fit(text: String box, width: USize): String val =>
    let w = Text.display_w(Text.truncate(text, width))
    var line: String ref = String
    line.append(Text.truncate(text, width))
    line.append(_spaces(width - w))
    line.clone()

  fun _spaces(n: USize): String val =>
    var s: String ref = String
    var i: USize = 0
    while i < n do
      s.push(' ')
      i = i + 1
    end
    s.clone()