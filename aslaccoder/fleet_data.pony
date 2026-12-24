"""
FleetDeck data layer.

FleetData is the snapshot the screen renders: the four panel line lists,
the riders cap meta, and the budget strip. M0 fills it from FakeFleet —
static sample data shaped like the brief's sketch. Later milestones swap
the producer (real sources: sentinel/github-watch state files, gh CLI,
df, git log) behind the same FleetData shape; the TUI never knows the
difference.
"""

class val FleetData
  """
  One screen's worth of fleet state.
  """
  let riders: Array[String val] val
  let riders_meta: (String val | None)
  let ci: Array[String val] val
  let watchdogs: Array[String val] val
  let queue: Array[String val] val
  let budget: String val

  new val create(
    riders': Array[String val] val,
    riders_meta': (String val | None),
    ci': Array[String val] val,
    watchdogs': Array[String val] val,
    queue': Array[String val] val,
    budget': String val)
    =>
    riders = riders'
    riders_meta = riders_meta'
    ci = ci'
    watchdogs = watchdogs'
    queue = queue'
    budget = budget'


primitive FakeFleet
  """
  The M0 data source: static sample data in the shape of the brief's
  sketch. ASCII-safe glyphs only — emoji widths vary across SSH
  terminals and break the box alignment.
  """
  fun data(): FleetData val =>
    FleetData(
      recover val
        let a = Array[String val]
        a.push("teardown-fix   fwk    [run]  06:30")
        a.push("livery-re      fwk    [done] 04:12")
        a.push("")
        a.push("yesterday: 2/2 done")
        a
      end,
      "cap 2/2",
      recover val
        let a = Array[String val]
        a.push("pony-webframework  PASS  16/16   2m")
        a.push("PonyIRCBot build   PASS         41m")
        a.push("PonyIRCBot smoke   RACE         41m")
        a
      end,
      recover val
        let a = Array[String val]
        a.push("sentinel   58893  OK    sweep 12m")
        a.push("gh-watch   58058  OK    sweep 27m")
        a.push("triage     armed  OK    issue#1")
        a
      end,
      recover val
        let a = Array[String val]
        a.push("1. merge PR#1 (build green)")
        a.push("2. post peg issue? draft ready")
        a.push("3. post postgres issue? ready")
        a
      end,
      "tokens [###------] 31%   disk [###------] 27%   actions 214/2000 min")