class val Config
  """
  Validated runtime configuration.

  Built once before any actor starts; actors hold it as a val and never
  mutate it.
  """
  let base_url: String val
  let model: String val
  let api_key: (String val | None)
  let cwd: String val
  let auto_approve: Bool

  new val create(
    base_url': String val,
    model': String val,
    api_key': (String val | None),
    cwd': String val,
    auto_approve': Bool)
    =>
    base_url = base_url'
    model = model'
    api_key = api_key'
    cwd = cwd'
    auto_approve = auto_approve'
