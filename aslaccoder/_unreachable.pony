primitive _Unreachable
  """
  Panic for code paths that should be structurally impossible.

  Prints file and line to stderr, then exits. Use this instead of silently
  swallowing errors when a failure would indicate a bug in the program
  logic, not an expected runtime condition.
  """

  fun apply(loc: SourceLoc = __loc) =>
    @fprintf(
      @pony_os_stderr(),
      "Unreachable code reached at %s:%lu\n".cstring(),
      loc.file().cstring(),
      loc.line())
    @exit(1)
