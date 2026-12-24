class val _Date
  let y: I64
  let m: USize
  let d: USize

  new val create(y': I64, m': USize, d': USize) =>
    y = y'
    m = m'
    d = d'


class val _Time
  let hh: USize
  let mm: USize
  let ss: USize

  new val create(hh': USize, mm': USize, ss': USize) =>
    hh = hh'
    mm = mm'
    ss = ss'


primitive Civil
  """
  Civil-time helpers for the fleet's state files: parse the timestamps
  they carry, turn them into epochs, and age them into short text.

  Two timestamp shapes occur in the fleet's data:
  - sentinel.log / watch.log: "YYYY-MM-DD HH:MM:SS" (local wall clock,
    treated as UTC — the box runs UTC)
  - fleet-rider roster: ISO8601 "YYYY-MM-DDTHH:MM:SSZ" (an optional
    fractional part is tolerated; a numeric offset is not — the
    contract's stamps are Z)

  Parsing is positional and lightly validated (separators and ranges);
  malformed input yields None rather than a wrong epoch.
  """

  fun epoch_from_ymd_hms(
    y: I64,
    m: USize,
    d: USize,
    hh: USize,
    mm: USize,
    ss: USize)
    : I64
    =>
    """
    Days-from-civil (Hinnant) + seconds: the UTC epoch of a civil date
    and time. Valid for any proleptic Gregorian year.
    """
    // Shift so March is the start of the year: leap day lands at the end.
    var yy: I64 = y
    var mp: USize = m
    if m <= 2 then
      yy = y - 1
      mp = m + 9
    else
      mp = m - 3
    end
    // Era = 400-year cycle; yoe = year-of-era [0, 399].
    var era: I64 = 0
    if yy >= 0 then
      era = yy / 400
    else
      era = (yy - 399) / 400
    end
    let yoe: I64 = yy - (era * 400)
    // Day-of-year [0, 365] for the March-started year.
    let doy: USize = ((((153 * mp) + 2) / 5) + d) - 1
    let doe: I64 =
      (((yoe * 365) + (yoe / 4)) - (yoe / 100)) + doy.i64()
    let days: I64 = ((era * 146097) + doe) - 719468
    (days * 86400) + (hh.i64() * 3600) + (mm.i64() * 60) + ss.i64()

  fun parse_log_time(s: String box): (I64 | None) =>
    """
    "YYYY-MM-DD HH:MM:SS" -> epoch, or None when malformed.
    """
    if s.size() < 19 then
      return None
    end
    match _date_at(s, 0)
    | let dt: _Date =>
      if not _at(s, 10, 0x20) then
        return None
      end
      match _time_at(s, 11)
      | let tm: _Time =>
        epoch_from_ymd_hms(
          dt.y, dt.m, dt.d, tm.hh, tm.mm, tm.ss)
      | None =>
        None
      end
    | None =>
      None
    end

  fun parse_iso8601(s: String box): (I64 | None) =>
    """
    "YYYY-MM-DDTHH:MM:SSZ" (optional ".fff" fraction) -> epoch, or None
    when malformed.
    """
    if s.size() < 20 then
      return None
    end
    match _date_at(s, 0)
    | let dt: _Date =>
      if not _at(s, 10, 0x54) then
        // 'T'
        return None
      end
      match _time_at(s, 11)
      | let tm: _Time =>
        // Optional fractional part, then the Z (index 19 in the minimal
        // shape "YYYY-MM-DDTHH:MM:SSZ").
        var i: USize = 19
        if (i < s.size()) and (_byte(s, i) == 0x2E) then
          i = i + 1
          while (i < s.size()) and _digit(_byte(s, i)) do
            i = i + 1
          end
        end
        if (i < s.size()) and (_byte(s, i) == 0x5A) then
          // 'Z'
          epoch_from_ymd_hms(dt.y, dt.m, dt.d, tm.hh, tm.mm, tm.ss)
        else
          None
        end
      | None =>
        None
      end
    | None =>
      None
    end

  fun age_text(now: I64, past: I64): String val =>
    """
    Short age of `past` relative to `now`: "45s", "12m", "3h", "2d".
    Future stamps (clock skew) clamp to "0s".
    """
    var delta = now - past
    if delta < 0 then
      delta = 0
    end
    var unit: String val = "s"
    var value: I64 = delta
    if delta >= 60 then
      value = delta / 60
      unit = "m"
    end
    if delta >= 3600 then
      value = delta / 3600
      unit = "h"
    end
    if delta >= 86400 then
      value = delta / 86400
      unit = "d"
    end
    let out = String
    out.append(value.string())
    out.append(unit)
    out.clone()

  // --- internals ---

  fun _date_at(s: String box, at: USize): (_Date | None) =>
    // "YYYY-MM-DD" at `at`: digits at 0-3, 5-6, 8-9; '-' at 4 and 7.
    if (at + 10) > s.size() then
      return None
    end
    if not _at(s, at + 4, 0x2D) or not _at(s, at + 7, 0x2D) then
      return None
    end
    if not _digits(s, at, 4) or not _digits(s, at + 5, 2)
      or not _digits(s, at + 8, 2)
    then
      return None
    end
    let dy = _num(s, at, 4).i64()
    let dm = _num(s, at + 5, 2)
    let dd = _num(s, at + 8, 2)
    if (dm < 1) or (dm > 12) or (dd < 1) or (dd > 31) then
      return None
    end
    _Date(dy, dm, dd)

  fun _time_at(s: String box, at: USize): (_Time | None) =>
    // "HH:MM:SS" at `at`: digits at 0-1, 3-4, 6-7; ':' at 2 and 5.
    if (at + 8) > s.size() then
      return None
    end
    if not _at(s, at + 2, 0x3A) or not _at(s, at + 5, 0x3A) then
      return None
    end
    if not _digits(s, at, 2) or not _digits(s, at + 3, 2)
      or not _digits(s, at + 6, 2)
    then
      return None
    end
    let thh = _num(s, at, 2)
    let tmm = _num(s, at + 3, 2)
    let tss = _num(s, at + 6, 2)
    if (thh > 23) or (tmm > 59) or (tss > 59) then
      return None
    end
    _Time(thh, tmm, tss)

  fun _at(s: String box, i: USize, b: U8): Bool =>
    if i >= s.size() then
      false
    else
      _byte(s, i) == b
    end

  fun _digits(s: String box, at: USize, n: USize): Bool =>
    var i: USize = 0
    while i < n do
      if not _digit(_byte(s, at + i)) then
        return false
      end
      i = i + 1
    end
    true

  fun _num(s: String box, at: USize, n: USize): USize =>
    var value: USize = 0
    var i: USize = 0
    while i < n do
      value = (value * 10) + (_byte(s, at + i) - 0x30).usize()
      i = i + 1
    end
    value

  fun _digit(b: U8): Bool =>
    (b >= 0x30) and (b <= 0x39)

  fun _byte(s: String box, i: USize): U8 =>
    try
      s(i)?
    else
      0
    end