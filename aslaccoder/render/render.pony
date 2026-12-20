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
    """
    Render the title bar, conversation, and input line into one ANSI
    string. `scroll` is the number of lines to offset up from the bottom
    of the conversation view (0 follows the newest content).
    """
    if (rows < 3) or (cols < 8) then
      return recover String end
    end

    var out: String ref = String
    out.append(ANSI.clear())
    out.append(_title_bar(title, status, cols))
    out.append("\r\n")

    // Conversation window.
    let conv_height = rows - 2
    let lines = _conversation_lines(items, cols)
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
    while (i < total) and (shown < conv_height) do
      try
        out.append(lines(i)?)
      else
        _Unreachable()
      end
      out.append("\r\n")
      i = i + 1
      shown = shown + 1
    end
    while shown < conv_height do
      out.append("\r\n")
      shown = shown + 1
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
