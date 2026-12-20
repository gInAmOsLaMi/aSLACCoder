use "collections"

actor Main
  new create(env: Env) =>
    let server = PonyWebMCP(env)
    let handler = recover iso StdinHandler(server) end
    env.input(consume handler)

class StdinHandler is InputNotify
  """
  Handles stdin input and dispatches lines to the server.
  """
  let _server: PonyWebMCP
  var _buf: String iso = recover iso String end

  new iso create(server: PonyWebMCP) =>
    _server = server

  fun ref apply(data: Array[U8] iso) =>
    _buf.append(consume data)
    while true do
      try
        let idx = _buf.find("\n")?
        let line = _buf.substring(0, idx)
        _buf = _buf.substring(idx + 1)
        _server.handle_line(consume line)
      else
        break
      end
    end

  fun ref dispose() => None

