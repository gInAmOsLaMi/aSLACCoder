use "files"
use "json"

primitive LiveFleet
  """
  Live local data for fleetdeck: the initial placeholder snapshot and
  the shared state-file readers.

  The panels fill asynchronously — GhCi (CI), DiskProbe (budget),
  WatchdogsProbe (watchdogs), RosterProbe (riders/queue) — so
  data() hands back placeholders only. The file readers and parsing
  helpers here are shared by the probes; they are pure so they can be
  tested without the real state files.
  """

  fun data(home: String val, root: AmbientAuth): FleetData val =>
    // home/root unused: the probes do the reads; the signature stays.
    FleetData(
      recover val
        let a = Array[String val]
        a.push("(loading roster...)")
        a
      end,
      None,
      recover val
        let a = Array[String val]
        a.push("(loading gh...)")
        a
      end,
      recover val
        let a = Array[String val]
        a.push("(probing watchdogs...)")
        a
      end,
      recover val
        let a = Array[String val]
        a.push("(loading roster...)")
        a
      end,
      "disk probing...")

  fun read_file(root: AmbientAuth, path: String val): (String val | None) =>
    let fp = FilePath(FileAuth(root), path)
    if not fp.exists() then
      return None
    end
    match OpenFile(fp)
    | let f: File =>
      f.read_string(33554432)
    | let _: FileErrNo =>
      None
    end

  // --- pure parsing helpers (unit tested) ---

  fun latest_log_timestamp(content: String box): String val =>
    """
    The last "YYYY-MM-DD HH:MM:SS" timestamp in the content, or "".
    """
    var result: String val = ""
    var line_start: USize = 0
    var i: USize = 0
    var done = false
    while not done do
      if i >= content.size() then
        let candidate = _timestamp_at(content, line_start)
        if candidate.size() > 0 then
          result = candidate
        end
        done = true
      else
        if _byte(content, i) == 0x0A then
          let candidate = _timestamp_at(content, line_start)
          if candidate.size() > 0 then
            result = candidate
          end
          line_start = i + 1
        end
        i = i + 1
      end
    end
    result

  fun latest_clock_time(content: String box): String val =>
    """
    The last line-leading "HH:MM:SS" in the content, or "".
    """
    var result: String val = ""
    var line_start: USize = 0
    var i: USize = 0
    var done = false
    while not done do
      if i >= content.size() then
        let candidate = _clock_at(content, line_start)
        if candidate.size() > 0 then
          result = candidate
        end
        done = true
      else
        if _byte(content, i) == 0x0A then
          let candidate = _clock_at(content, line_start)
          if candidate.size() > 0 then
            result = candidate
          end
          line_start = i + 1
        end
        i = i + 1
      end
    end
    result

  fun count_lines(content: String box): USize =>
    """
    The number of non-empty lines.
    """
    var count: USize = 0
    var line_len: USize = 0
    for b in content.values() do
      if b == 0x0A then
        if line_len > 0 then
          count = count + 1
        end
        line_len = 0
      else
        line_len = line_len + 1
      end
    end
    if line_len > 0 then
      count = count + 1
    end
    count

  fun count_handled(text: String val): USize =>
    """
    Issues the sentinel has handled: the leaf count of state.json's
    `handled` map (repo -> issue id -> record). 0 when unparseable.
    """
    match JSONParser.parse(text)
    | let v: JSONValue =>
      match v
      | let root: JSONObject =>
        try
          match root("handled")?
          | let handled: JSONObject =>
            var total: USize = 0
            for repos in handled.values() do
              match repos
              | let issues: JSONObject =>
                total = total + issues.size()
              else
                None
              end
            end
            total
          else
            0
          end
        else
          0
        end
      else
        0
      end
    | let _: JSONParseError =>
      0
    end

  fun _timestamp_at(content: String box, start: USize): String val =>
    // "YYYY-MM-DD HH:MM:SS" — 19 chars with separators at 4,7,10,13,16.
    if (start + 19) > content.size() then
      return ""
    end
    if (_byte(content, start + 4) != 0x2D)
      or (_byte(content, start + 7) != 0x2D)
      or (_byte(content, start + 10) != 0x20)
      or (_byte(content, start + 13) != 0x3A)
      or (_byte(content, start + 16) != 0x3A)
    then
      return ""
    end
    if not _digits(content, start, 4) or not _digits(content, start + 5, 2)
      or not _digits(content, start + 8, 2) or not _digits(content, start + 11, 2)
      or not _digits(content, start + 14, 2) or not _digits(content, start + 17, 2)
    then
      return ""
    end
    let out = String
    out.append(content.substring(start.isize(), (start + 19).isize()))
    out.clone()

  fun _clock_at(content: String box, start: USize): String val =>
    // "HH:MM:SS" — 8 chars, ':' at 2 and 5.
    if (start + 8) > content.size() then
      return ""
    end
    if (_byte(content, start + 2) != 0x3A)
      or (_byte(content, start + 5) != 0x3A)
    then
      return ""
    end
    if not _digits(content, start, 2) or not _digits(content, start + 3, 2)
      or not _digits(content, start + 6, 2)
    then
      return ""
    end
    let out = String
    out.append(content.substring(start.isize(), (start + 8).isize()))
    out.clone()

  fun _digits(content: String box, start: USize, n: USize): Bool =>
    var i: USize = 0
    while i < n do
      let b = _byte(content, start + i)
      if (b < 0x30) or (b > 0x39) then
        return false
      end
      i = i + 1
    end
    true

  fun _byte(s: String box, i: USize): U8 =>
    try
      s(i)?
    else
      0
    end