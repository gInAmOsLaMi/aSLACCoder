primitive Wrap
  """
  Greedy word wrap for terminal rendering.

  Width counts codepoints, not display columns. Hard newlines in the input
  are preserved; words longer than the width are split at codepoint
  boundaries; runs of spaces collapse to a single break.
  """

  fun lines(text: String box, width: USize): Array[String ref] =>
    """
    Wrap text into lines of at most `width` codepoints.
    """
    if width == 0 then
      return Array[String ref]
    end

    let st = _State(width)
    for b in text.values() do
      match b
      | '\n' =>
        st.flush_word()
        st.push_line()
      | ' ' | '\t' =>
        st.flush_word()
      else
        st.add_byte(b)
      end
    end
    st.flush_word()
    st.push_line_final()
    st.out


class _State
  """
  Accumulator for Wrap.lines. Owned by one caller; never shared.
  """
  let out: Array[String ref] = Array[String ref]
  let width: USize
  var line: String ref = String
  var line_width: USize = 0
  var word: String ref = String
  var word_width: USize = 0

  new create(width': USize) =>
    width = width'

  fun ref add_byte(b: U8) =>
    word.push(b)
    if (b and 0xC0) != 0x80 then
      word_width = word_width + 1
    end

  fun ref flush_word() =>
    if word.size() == 0 then
      return
    end
    if line_width > 0 then
      if (line_width + 1 + word_width) <= width then
        line.push(' ')
        line_width = line_width + 1
      else
        out.push(line = String)
        line_width = 0
      end
    end
    if word_width > width then
      // Hard-split an overlong word across lines.
      var remaining = word
      var rem_width = word_width
      while rem_width > width do
        out.push(Text.first(remaining, width))
        remaining = Text.rest(remaining, width)
        rem_width = rem_width - width
      end
      line = consume remaining
      line_width = rem_width
    else
      line.append(word)
      line_width = line_width + word_width
    end
    word = String
    word_width = 0

  fun ref push_line() =>
    out.push(line = String)
    line_width = 0

  fun ref push_line_final() =>
    if (line.size() > 0) or (line_width > 0) then
      out.push(line = String)
      line_width = 0
    end
