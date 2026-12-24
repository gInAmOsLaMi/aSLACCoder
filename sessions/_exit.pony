use @exit[None](status: I32)

primitive _Exit
  """
  Terminate the process immediately. Batch modes (session import) use
  this after their report; the TUI restores the terminal first. Private
  to the sessions package — aslaccoder has its own Exit.
  """
  fun apply(status: I32 = 0) =>
    @exit(status)
