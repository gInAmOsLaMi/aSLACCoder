interface LiveNotify
  """
  The live data sources report back to the TUI: CI lines (GhCi), the
  budget strip's disk segment (DiskProbe), and the WATCHDOGS panel
  (WatchdogsProbe). Each panel keeps its last good snapshot until a new
  one lands, so a slow or failed fetch never blanks the screen.
  """
  be ci_update(lines: Array[String val] val)
  be ci_error(msg: String val)
  be budget_update(line: String val)
  be budget_error(msg: String val)
  be watchdogs_update(lines: Array[String val] val)
  be roster_update(
    riders: Array[String val] val,
    queue: Array[String val] val,
    meta: (String val | None),
    budget: String val)
  be cmd_update(segment: String val)