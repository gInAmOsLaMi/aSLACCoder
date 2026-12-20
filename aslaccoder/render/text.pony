primitive Text
  """
  Codepoint-aware text operations for terminal rendering.

  Widths count codepoints, not display columns: East Asian wide characters
  occupy two columns on screen but count as one here.

  Input parameters are `String box` so callers can pass ref or val strings;
  results are freshly built ephemeral strings.
  """

  fun count(s: String box): USize =>
    """
    The number of codepoints in s.
    """
    s.codepoints()

  fun truncate(s: String box, width: USize): String iso^ =>
    """
    A copy of the first `width` codepoints of s.
    """
    first(s, width)

  fun first(s: String box, n: USize): String iso^ =>
    """
    The first n codepoints of s as a new string. Splitting happens at
    codepoint boundaries, so multi-byte characters stay intact.
    """
    var buf = recover String end
    var seen: USize = 0
    for b in s.values() do
      if (b and 0xC0) != 0x80 then
        if seen == n then
          return buf
        end
        seen = seen + 1
      end
      buf.push(b)
    end
    buf

  fun rest(s: String box, n: USize): String iso^ =>
    """
    Everything in s after the first n codepoints, at a codepoint boundary.
    """
    var buf = recover String end
    var seen: USize = 0
    var in_rest = false
    for b in s.values() do
      let is_start = (b and 0xC0) != 0x80
      if is_start and (seen == n) then
        in_rest = true
      end
      if in_rest then
        buf.push(b)
      end
      if is_start then
        seen = seen + 1
      end
    end
    buf
