"""
# MCP Client Package

Model Context Protocol client for aSLACCoder, over stdio.

`MCPClient` spawns an MCP server process, performs the initialize
handshake, and lists the server's tools. The tools travel to the model
under the `mcp__` prefix (so they can never collide with the built-in
tool names), and the model's calls to them are forwarded as `tools/call`
requests whose results come back through the same ToolNotify channel the
built-in tools use.

The wire protocol is newline-delimited JSON-RPC 2.0: one request per
line, one response per line, matched by id.
"""