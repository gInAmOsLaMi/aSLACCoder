use "time"

class RefreshTick is TimerNotify
  """
  Fires the dashboard's periodic refresh: forward to the TUI. Returning
  true keeps the interval alive.
  """
  let _tui: Tui tag

  new create(tui: Tui tag) =>
    _tui = tui

  fun ref apply(timer: Timer, count: U64): Bool =>
    _tui.tick()
    true