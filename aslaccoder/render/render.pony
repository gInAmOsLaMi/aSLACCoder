"""
# Render Package

Pure screen-model logic for the aSLACCoder TUI: word wrap, input-line
editing, and full-screen ANSI composition. No I/O; every function is
deterministic and testable.

Builders are explicit `String ref` locals: a ref receiver accepts ref
methods directly, with no constraint on argument capabilities. Results
that cross actor boundaries are cloned into ephemeral strings.
"""

use "term"

class RenderItem
  """
  One conversation entry: a label, the ANSI color for it, and text.
  """
  let label: String
  let color: String
  let text: String

  new create(label': String, color': String, text': String) =>
    label = label'
    color = color'
    text = text'


class val PanelLine
  """
  One line of the agent-files panel: how far it is indented, the name
  (folders carry no trailing slash — the renderer adds it), and the
  kind: 0 = folder, 1 = created, 2 = modified.
  """
  let indent: USize
  let text: String val
  let kind: U8

  new val create(indent': USize, text': String val, kind': U8) =>
    indent = indent'
    text = text'
    kind = kind'


primitive Panel
  """
  Builds the right-hand panel from the files the agent touched: a
  folder tree with a marker per file. Pure — unit tested without a
  terminal.
  """

  fun lines(files: Array[(String val, Bool)]): Array[PanelLine] val =>
    """
    (path, created) pairs become folder-tree lines: folders and files
    sorted alphabetically at every level, a path touched twice shown
    once. An empty or all-invalid list yields an empty panel.
    """
    let entries = Array[(String val, USize, String val, U8)]
    let folder_keys = Array[String val]
    let file_keys = Array[String val]
    for entry in files.values() do
      let path = entry._1
      let created = entry._2
      let segs = _segments(path)
      if segs.size() > 0 then
        var prefix: String ref = String
        var s: USize = 0
        while s < (segs.size() - 1) do
          if s > 0 then
            prefix.push('/')
          end
          prefix.append(_seg(segs, s))
          let folder_key: String val = prefix.clone()
          if not _contains(folder_keys, folder_key) then
            folder_keys.push(folder_key)
            let sk = String
            sk.append(folder_key)
            sk.push('/')
            // The trailing slash keeps a folder ahead of its own
            // contents when the keys are compared.
            entries.push((sk.clone(), s, _seg(segs, s), 0))
          end
          s = s + 1
        end
        if not _contains(file_keys, path) then
          file_keys.push(path)
          entries.push(
            (
              path,
              segs.size() - 1,
              _seg(segs, segs.size() - 1),
              if created then 1 else 2 end))
        end
      end
    end
    _sort_entries(entries)
    let out = Array[PanelLine]
    for e in entries.values() do
      out.push(PanelLine(e._2, e._3, e._4))
    end
    out.clone()

  fun cell(
    tree: Array[PanelLine] val,
    width: USize,
    height: USize)
    : Array[String ref]
    =>
    """
    The panel's rows: a header, a rule, then the tree — names colored
    (grey folders, green created, yellow modified) with the marker at
    the right edge. Rows are padded to width; missing rows are blank;
    a tree taller than the panel is cut at the bottom.
    """
    let out = Array[String ref]

    var header: String ref = String
    header.append(ANSI.bold())
    header.append(" agent files")
    out.push(consume header)

    var rule: String ref = String
    rule.append(ANSI.grey())
    var r: USize = 0
    while r < width do
      rule.append("─")
      r = r + 1
    end
    out.push(consume rule)

    for line in tree.values() do
      var row: String ref = String
      var ind: USize = 0
      while ind < (line.indent * 2) do
        row.push(' ')
        ind = ind + 1
      end
      let indent_w = line.indent * 2
      let avail =
        if width > (indent_w + 3) then width - indent_w - 3 else 0 end
      var full_name = String
      full_name.append(line.text)
      if line.kind == 0 then
        full_name.push('/')
      end
      let shown: String val = Text.truncate(full_name, avail).clone()
      let color =
        match line.kind
        | 1 => ANSI.green()
        | 2 => ANSI.yellow()
        else ANSI.grey()
        end
      row.append(color)
      row.append(shown)
      row.append(ANSI.reset())
      let shown_w = shown.codepoints()
      var pad: USize = 0
      if width > (indent_w + shown_w + 2) then
        pad = width - indent_w - shown_w - 2
      end
      var p: USize = 0
      while p < pad do
        row.push(' ')
        p = p + 1
      end
      let marker =
        match line.kind
        | 1 => "+"
        | 2 => "~"
        else " "
        end
      row.append(marker)
      row.push(' ')
      out.push(consume row)
    end

    var h = out.size()
    while h < height do
      out.push(String)
      h = h + 1
    end
    if out.size() > height then
      let trimmed = Array[String ref](height)
      var t: USize = 0
      while t < height do
        try
          trimmed.push(out(t)?)
        else
          _Unreachable()
        end
        t = t + 1
      end
      return trimmed
    end
    out

  fun _segments(path: String val): Array[String val] val =>
    let out = Array[String val]
    var start: USize = 0
    var i: USize = 0
    while i < path.size() do
      if _byte(path, i) == 0x2F then
        if i > start then
          let seg = String
          seg.append(path.substring(start.isize(), i.isize()))
          out.push(seg.clone())
        end
        start = i + 1
      end
      i = i + 1
    end
    if start < path.size() then
      let seg = String
      seg.append(path.substring(start.isize()))
      out.push(seg.clone())
    end
    out.clone()

  fun _seg(segs: Array[String val] val, i: USize): String val =>
    try
      segs(i)?
    else
      ""
    end

  fun _contains(keys: Array[String val], key: String val): Bool =>
    for k in keys.values() do
      if k == key then
        return true
      end
    end
    false

  fun _byte(s: String box, i: USize): U8 =>
    try
      s(i)?
    else
      0
    end

  // Insertion sort by the string key; the lists are small.
  fun _sort_entries(entries: Array[(String val, USize, String val, U8)]) =>
    try
      var i: USize = 1
      while i < entries.size() do
        let cur = entries(i)?
        var j = i
        while (j > 0) and (_str_cmp(entries(j - 1)?._1, cur._1) > 0) do
          entries(j)? = entries(j - 1)?
          j = j - 1
        end
        entries(j)? = cur
        i = i + 1
      end
    else
      // Indices come from the array's own size; unreachable in practice.
      _Unreachable()
    end

  fun _str_cmp(a: String box, b: String box): I32 =>
    let n =
      if a.size() < b.size() then a.size() else b.size() end
    var i: USize = 0
    var result: I32 = 0
    while (i < n) and (result == 0) do
      let ca = _byte(a, i).i32()
      let cb = _byte(b, i).i32()
      if ca != cb then
        result = ca - cb
      end
      i = i + 1
    end
    if result != 0 then
      result
    else
      (a.size().isize() - b.size().isize()).i32()
    end


primitive Render
  """
  Composes the full screen as a single ANSI string.
  """

  fun screen(
    items: Array[RenderItem],
    input: String box,
    cursor_cp: USize,
    status: String box,
    scroll: USize,
    rows: USize,
    cols: USize,
    title: String box)
    : String iso^
    =>
    screen_with_panel(
      items,
      input,
      cursor_cp,
      status,
      scroll,
      rows,
      cols,
      title,
      recover val Array[PanelLine] end)

  fun screen_with_panel(
    items: Array[RenderItem],
    input: String box,
    cursor_cp: USize,
    status: String box,
    scroll: USize,
    rows: USize,
    cols: USize,
    title: String box,
    tree: Array[PanelLine] val)
    : String iso^
    =>
    """
    Render the title bar, conversation, and input line into one ANSI
    string. `scroll` is the number of lines to offset up from the bottom
    of the conversation view (0 follows the newest content).

    When the terminal is wide enough and the agent-files tree is not
    empty, the conversation gets a right-hand panel: a separator column
    and the tree beside it. The input line stays full-width.
    """
    if (rows < 3) or (cols < 8) then
      return recover String end
    end

    let panel_w: USize =
      if (cols >= 80) and (tree.size() > 0) then 32 else 0 end
    let conv_cols =
      if panel_w > 0 then cols - panel_w - 1 else cols end

    var out: String ref = String
    out.append(ANSI.clear())
    out.append(_title_bar(title, status, cols))
    out.append("\r\n")

    // Conversation window.
    let conv_height = rows - 2
    let lines = _conversation_lines(items, conv_cols)
    var panel_rows = Array[String ref]
    if panel_w > 0 then
      panel_rows = Panel.cell(tree, panel_w, conv_height)
    end
    let total = lines.size()
    var start: USize = 0
    if total > conv_height then
      let max_scroll = total - conv_height
      if scroll > max_scroll then
        start = total - conv_height
      else
        start = max_scroll - scroll
      end
    end
    var shown: USize = 0
    var i = start
    var pr: USize = 0
    while (i < total) and (shown < conv_height) do
      try
        let conv_line = lines(i)?
        let cl: String val = Text.truncate(conv_line, conv_cols).clone()
        let cw = Text.display_w(cl)
        out.append(cl)
        var fill: USize = 0
        while fill < (conv_cols - cw) do
          out.push(' ')
          fill = fill + 1
        end
        if panel_w > 0 then
          out.append(ANSI.grey())
          out.append("│")
          out.append(ANSI.reset())
          if pr < panel_rows.size() then
            out.append(panel_rows(pr)?)
          else
            var sp: USize = 0
            while sp < panel_w do
              out.push(' ')
              sp = sp + 1
            end
          end
        end
      else
        _Unreachable()
      end
      out.append("\r\n")
      i = i + 1
      shown = shown + 1
      pr = pr + 1
    end
    while shown < conv_height do
      // Fill the remaining rows: conversation side blank, panel side
      // continues its top-aligned content.
      var fill2: USize = 0
      while fill2 < conv_cols do
        out.push(' ')
        fill2 = fill2 + 1
      end
      if panel_w > 0 then
        out.append(ANSI.grey())
        out.append("│")
        out.append(ANSI.reset())
        if pr < panel_rows.size() then
          try
            out.append(panel_rows(pr)?)
          else
            _Unreachable()
          end
        else
          var sp: USize = 0
          while sp < panel_w do
            out.push(' ')
            sp = sp + 1
          end
        end
      end
      out.append("\r\n")
      shown = shown + 1
      pr = pr + 1
    end

    // Input line.
    let prompt = "▸ "
    let prompt_w = prompt.codepoints()
    out.append(prompt)
    out.append(Text.truncate(input, cols - prompt_w))
    out.append(ANSI.erase())

    // Place the cursor on the input line.
    var cursor_x = prompt_w + cursor_cp + 1
    if cursor_x > cols then
      cursor_x = cols
    end
    out.append(ANSI.cursor(cursor_x.u32(), rows.u32()))

    // The result crosses an actor boundary; hand back an ephemeral copy.
    out.clone()

  fun _title_bar(
    title: String box,
    status: String box,
    cols: USize)
    : String ref
    =>
    var left: String ref = String
    left.append(" ")
    left.append(title)
    left.append(" ")

    var right: String ref = String
    right.append(status)
    right.append(" ")

    let left_t = Text.truncate(left, cols)
    let lw = left_t.codepoints()
    let rw = right.codepoints()

    var line: String ref = String
    line.append(ANSI.reverse(true))
    line.append(consume left_t)
    if (lw + rw) <= cols then
      var i: USize = 0
      while i < (cols - lw - rw) do
        line.push(' ')
        i = i + 1
      end
      line.append(right)
    end
    line.append(ANSI.reverse(false))
    line

  fun _conversation_lines(
    items: Array[RenderItem],
    cols: USize)
    : Array[String ref]
    =>
    let out = Array[String ref]
    for item in items.values() do
      var prefix: String ref = String
      let has_prefix = item.label.size() > 0
      if has_prefix then
        prefix.append(item.label)
        prefix.append(" ▸ ")
      end
      let prefix_w = prefix.codepoints()
      let content_w =
        if cols > (prefix_w + 2) then cols - prefix_w else cols end
      let wrapped = Wrap.lines(item.text, content_w)
      var first = true
      for wl in wrapped.values() do
        var line: String ref = String
        if first then
          if has_prefix then
            line.append(item.color)
            line.append(prefix)
            line.append(ANSI.reset())
          end
          line.append(wl)
          out.push(consume line)
          first = false
        else
          var i: USize = 0
          while i < prefix_w do
            line.push(' ')
            i = i + 1
          end
          line.append(wl)
          out.push(consume line)
        end
      end
      if wrapped.size() == 0 then
        out.push(String)
      end
    end
    out
