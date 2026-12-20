# aSLACCoder

A terminal AI coding agent written in Pony.

**Status: phase 6 — complete.** Tools, workspace jail, confirmations,
MCP, opt-in session persistence in PostgreSQL, and TLS for https base
URLs (system trust store by default, `--ca-bundle` for custom CAs).
The agent reads/writes/edits files, searches, lists, and runs shell
commands inside a `--cwd` jail (mutating tools ask first, unless
`--yolo`), drives any MCP server over stdio — its tools join the model's
tool set under the `mcp__` prefix — and, with `--db-url`, persists the
conversation in PostgreSQL and restores it with `--resume`. Nothing
touches the database unless `--db-url` is given; by default the
conversation lives in memory for the life of the process.

## Build

```bash
make               # release build -> build/aslaccoder
make config=debug  # fast debug build (--debug --thin-lto)
make test          # build and run the unit tests (render + llm + tools + mcp)
make clean
```

Requires ponyc 0.78+ (uses the stdlib `term`, `http_client`, and `json`
packages). No corral: local packages are resolved with `ponyc -p` against
the project root. TLS uses OpenSSL 3.x by default; override with
`make ssl=libressl` if needed.

## Usage

```bash
# Against a local Ollama, working in the current project:
./build/aslaccoder --base-url http://localhost:11434/v1 --model qwen2.5-coder:3b

# Against anything OpenAI-compatible (vLLM, llama.cpp server, OpenRouter...),
# with the web-fetch MCP server attached:
./build/aslaccoder --base-url https://openrouter.ai/api/v1 \
    --model <model-name> --api-key <key> \
    --mcp ./mcp/pony-mcp-text

# With session persistence in PostgreSQL (unix socket), restored on restart:
./build/aslaccoder --base-url http://localhost:11434/v1 --model qwen2.5-coder:3b \
    --db-url "host=/var/run/postgresql user=me dbname=mydb" --resume
```

| Flag | Meaning |
|------|---------|
| `--base-url` | OpenAI-compatible API base URL (default: `http://localhost:11434/v1`) |
| `--model` | model name |
| `--api-key` | API key (sent as a bearer token) |
| `--cwd` | project directory the agent works in (the tool jail) |
| `--yolo` | skip confirmation prompts (not recommended) |
| `--mcp` | path to an MCP server binary; spawned over stdio, its tools are offered to the model |
| `--db-url` | libpq conninfo; enables session persistence in PostgreSQL (`PGPASSWORD`/`.pgpass` work) |
| `--resume` | with `--db-url`: restore the most recent session for this workspace |
| `--ca-bundle` | PEM file to trust for https base URLs (default: the system trust store) |

Settings can live in `~/.config/aslaccoder/config.json` instead of being
retyped every run:

```json
{
  "base-url": "http://localhost:11434/v1",
  "model": "qwen2.5-coder:3b",
  "api-key": "...",
  "cwd": "/path/to/project",
  "mcp": "/path/to/pony-mcp-text",
  "db-url": "host=/var/run/postgresql user=me dbname=mydb",
  "ca-bundle": "/path/to/ca.pem"
}
```

CLI flags override the file; the file overrides built-in defaults; keys
you omit fall through. A missing file is normal; a malformed one is
reported on stderr and ignored. Keep the file `chmod 600` when it holds
an api-key. `--resume` and `--yolo` stay per-run.

In the TUI: type and press Enter to send; Up/Down browse input history;
PageUp/PageDown scroll the conversation; Esc cancels the in-flight turn;
Ctrl-C quits (restores the terminal). On terminals 80 columns or wider,
the right-hand panel shows the workspace files the agent creates or
edits, in folder structure — `+` created, `~` modified; restored
sessions repopulate it.

The model gets six built-in tools — `read_file`, `write_file`, `edit_file`,
`list_dir`, `search`, `run_command` — confined to the `--cwd` workspace.
Mutating tools (`write_file`, `edit_file`, `run_command`) ask first:
`y` approves once, `n` denies, `a` always approves for the session;
`--yolo` skips the prompts. MCP server tools (`mcp__` prefix) are
read-only fetchers and run without confirmation.

The conversation is append-only across turns, so servers with prompt/KV
caching (Ollama, vLLM) reuse the shared prefix and later turns are cheaper
and faster. Nothing is written to disk: the conversation lives in memory
for the life of the process. When this process exits, any MCP server sees
EOF on its stdin and shuts itself down.

## Architecture

```
Main ── parses args, builds the terminal stack, wires actors
 ├── Tui          owns the screen: conversation view, input line,
 │                confirmation prompts, agent-files panel, lifecycle
 ├── Agent        conversation loop: turn state machine, tool batches,
 │                confirm routing, MCP handshake gating
 ├── ANSITerm     stdlib `term`: raw mode, escape decoding, resize signals
 ├── LlmClient    OpenAI-compatible SSE streaming (llm/)
 ├── ToolRunner   file/shell tools inside the workspace jail (tools/)
 └── MCPClient    optional MCP server over stdio (mcpclient/)
```

- `aslaccoder/render/` — pure, tested screen logic: word wrap, input-line
  editing state, full-screen ANSI composition. No I/O; unit tested.
- `tools/` — `WorkspaceOps` (synchronous, tested): every path is resolved
  against the workspace lexically and refused if it escapes;
  `ToolRunner` (actor) delegates file tools to it and runs shell commands
  via `StartProcess`.
- `mcpclient/` — `MCPClient` (actor): spawns the server, runs the
  initialize handshake, lists tools, forwards `tools/call`s, and matches
  responses by JSON-RPC id. The pure wire-shape translations live in
  `MCPTools` and are unit tested without a server.
- The TUI renders the whole screen per update and flushes each write
  (`OutStream` is buffered). Degenerate terminal sizes (non-tty stdin) are
  ignored rather than blanking the screen.
- Messages cross actor boundaries as `val`/`iso`; the agent's conversation
  history is append-only to exploit server-side prompt/KV caching.

## Roadmap

1. **Phase 1 (done)** — TUI core, clean shutdown.
2. **Phase 2 (done)** — LLM client: OpenAI-compatible chat completions with
   SSE streaming (`http_client` + `json`, stdlib), multi-turn append-only
   loop, Esc-to-cancel, reconnect on stale connections.
3. **Phase 3 (done)** — tools: file read/write/edit, search, directory
   listing, shell execution; confirmation prompts (y/n/a) unless `--yolo`;
   workspace path jail (agent confined to `--cwd`).
4. **Phase 4 (done)** — MCP client over stdio: `--mcp PATH` spawns the
   server, the initialize/tools-list handshake gates the first turn, and
   the server's tools join the model's tool set under the `mcp__` prefix.
   A server that fails to start degrades to built-ins with a visible
   error. MCP tools are read-only fetchers, so they skip confirmations.
5. **Phase 5 (done)** — session persistence in PostgreSQL via the local
   `aslasql` package (unix-socket conninfo), behind the opt-in `--db-url`
   flag; `--resume` restores the most recent session for the workspace.
   Nothing is cached by default: no session files, no response cache; the
   conversation lives in memory for the life of the process. A failed
   handshake degrades to memory-only with one visible error.
6 **Phase 6 (done)** — TLS for https base URLs. The client carries a
   configured `SSLContext`: the system trust store by default, or a
   `--ca-bundle` PEM file. Verified against a local HTTPS server with a
   self-signed certificate: rejected without the bundle, full chat
   completion with it. `ssl` is in `net`; OpenSSL comes from the system.
7. **Phase 7 (not started)** — quality-of-life extensions:
   - **Persistent config file** — `~/.config/aslaccoder/config.json`
     holding base-url, model, api-key, cwd, mcp, db-url, and ca-bundle,
     so an ordinary run is just `aslaccoder` with no flags. CLI flags
     override the file; the file overrides built-in defaults. (An
     optional project-level `.aslaccoder.json` can follow for per-repo
     settings.)
   - **Session selection** — `--resume <id>` to continue a specific
     session, plus a way to list/browse the stored sessions for a
     workspace (id, created time, model, message count).
   - **Session cleanup** — expiry or pruning of old sessions, so they
     do not accumulate forever; a retention flag or age limit.
   - **Schema migrations** — versioning for the `aslaccoder_sessions` /
     `aslaccoder_messages` schema, so future changes upgrade existing
     databases instead of relying on `CREATE TABLE IF NOT EXISTS` alone.
Local packages in this repo (used by later phases, resolved with `-p`,
never corral): `aslasql`, `dbquery`, `pgclient`, `ponypq`, `sqlgen`,
`unix_socket`, `mcp`.

## Tests

```bash
make test
```

Five suites, 32 tests:

- **render** — text truncation/splitting at codepoint boundaries, word wrap
  (including UTF-8 and hard splits), input-line editing and history, screen
  composition.
- **llm** — SSE parsing (split chunks, fragmented tool calls, malformed
  input), request serialization, endpoint parsing.
- **tools** — the workspace jail: lexical path resolution and escape
  rejection, read/write/edit (including overwrite and ambiguous-match
  rules), directory listing, recursive search.
- **mcp** — `mcp__` naming, tools/list → OpenAI schema translation,
  tools/call result text extraction, JSON-RPC error surfacing.
- **sessions** — tool-call JSON codec round-trips and garbage handling.

## For upgrades
  Check for baked packages `base64`, `binary_codec`, `cli`, `constrained_types`,
  `files`, `format`, `iregex`, `itertools`, `math`, `init`, `random`, `runtime_info`,
  `runtime_tracing`, `signals`, `strings`, `term`, `time`, `uri`. `builtin`.
