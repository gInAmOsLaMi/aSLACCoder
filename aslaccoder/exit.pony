primitive Exit
  """
  Terminate the process immediately.

  Used for shutdown paths that must not wait for the runtime to drain,
  after any terminal state has been restored.
  """
  fun apply(status: I32 = 0) =>
    @exit(status)
