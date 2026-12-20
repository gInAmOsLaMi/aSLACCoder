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
  let mcp_path: (String val | None)
  let db_url: (String val | None)
  let resume: Bool
  let ca_bundle: (String val | None)

  new val create(
    base_url': String val,
    model': String val,
    api_key': (String val | None),
    cwd': String val,
    auto_approve': Bool,
    mcp_path': (String val | None),
    db_url': (String val | None),
    resume': Bool,
    ca_bundle': (String val | None))
    =>
    base_url = base_url'
    model = model'
    api_key = api_key'
    cwd = cwd'
    auto_approve = auto_approve'
    mcp_path = mcp_path'
    db_url = db_url'
    resume = resume'
    ca_bundle = ca_bundle'