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

  fun display_w(s: String box): USize =>
    """
    Display width: codepoints, minus ANSI escape sequences, which take
    no columns on screen. UTF-8 continuation bytes are not counted.
    """
    var w: USize = 0
    var in_csi = false
    var saw_esc = false
    for b in s.values() do
      if in_csi then
        if (b >= 0x40) and (b <= 0x7E) then
          in_csi = false
        end
      elseif saw_esc then
        saw_esc = false
        if b == 0x5B then
          in_csi = true
        end
      elseif b == 0x1B then
        saw_esc = true
      elseif (b and 0xC0) != 0x80 then
        w = w + 1
      end
    end
    w

  fun truncate(s: String box, width: USize): String iso^ =>
    """
    A copy of the first `width` codepoints of s. ANSI escape sequences
    take no columns and are not counted; sequences after the cut are
    dropped.
    """
    first(s, width)

  fun first(s: String box, n: USize): String iso^ =>
    """
    The first n codepoints of s as a new string. Splitting happens at
    codepoint boundaries, so multi-byte characters stay intact. ANSI
    escape sequences are carried through without counting toward n, and
    dropped once n codepoints have been seen.
    """
    var buf = recover String end
    var seen: USize = 0
    var in_csi = false
    var saw_esc = false
    for b in s.values() do
      if in_csi then
        buf.push(b)
        if (b >= 0x40) and (b <= 0x7E) then
          in_csi = false
        end
      elseif saw_esc then
        saw_esc = false
        buf.push(b)
        if b == 0x5B then
          in_csi = true
        end
      elseif b == 0x1B then
        if seen == n then
          return buf
        end
        saw_esc = true
        buf.push(b)
      elseif (b and 0xC0) != 0x80 then
        if seen == n then
          return buf
        end
        seen = seen + 1
        buf.push(b)
      else
        buf.push(b)
      end
    end
    buf

  fun rest(s: String box, n: USize): String iso^ =>
    """
    Everything in s after the first n codepoints, at a codepoint
    boundary. ANSI escape sequences take no columns and are not counted:
    sequences before the boundary are dropped, sequences starting inside
    the rest are carried through.
    """
    var buf = recover String end
    var seen: USize = 0
    var in_rest = false
    var in_csi = false
    var saw_esc = false
    for b in s.values() do
      if in_csi then
        if in_rest then
          buf.push(b)
        end
        if (b >= 0x40) and (b <= 0x7E) then
          in_csi = false
        end
      elseif saw_esc then
        saw_esc = false
        if in_rest then
          buf.push(b)
        end
        if b == 0x5B then
          in_csi = true
        end
      elseif b == 0x1B then
        // Track the sequence so its bytes aren't counted as visible —
        // carry it only once in the rest.
        saw_esc = true
        if in_rest then
          buf.push(b)
        end
      else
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
    end
    buf
