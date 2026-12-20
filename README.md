# aSLACCoder

A terminal AI coding agent written in Pony.

**Status: phase 2** — multi-turn LLM chat. The TUI, the OpenAI-compatible
streaming client, and the multi-turn conversation loop work end to end
(verified against a mock server: history grows append-only, 2 → 4 → 6
messages across turns). Tools land in phase 3.

## Build

```bash
make               # release build -> build/aslaccoder
make config=debug  # fast debug build (--debug --thin-lto)
make test          # build and run the unit tests (render + llm)
make clean
```

Requires ponyc 0.78+ (uses the stdlib `term`, `http_client`, and `json`
packages). No corral: local packages are resolved with `ponyc -p` against
the project root. TLS uses OpenSSL 3.x by default; override with
`make ssl=libressl` if needed.

## Usage

```bash
# Against a local Ollama:
./build/aslaccoder --base-url http://localhost:11434/v1 --model qwen2.5-coder:3b

# Against anything OpenAI-compatible (vLLM, llama.cpp server, OpenRouter...):
./build/aslaccoder --base-url https://openrouter.ai/api/v1 \
    --model <model-name> --api-key <key>
```

| Flag | Meaning |
|------|---------|
| `--base-url` | OpenAI-compatible API base URL (default: `http://localhost:11434/v1`) |
| `--model` | model name |
| `--api-key` | API key (sent as a bearer token) |
| `--cwd` | project directory the agent works in (used from phase 3) |
| `--yolo` | skip confirmation prompts (not recommended) |

In the TUI: type and press Enter to send; Up/Down browse input history;
PageUp/PageDown scroll the conversation; Esc cancels the in-flight turn;
Ctrl-C quits (restores the terminal).

The conversation is append-only across turns, so servers with prompt/KV
caching (Ollama, vLLM) reuse the shared prefix and later turns are cheaper
and faster. Nothing is written to disk: the conversation lives in memory
for the life of the process.

## Architecture

```
Main ── parses args, builds the terminal stack, wires actors
 ├── Tui        owns the screen: conversation view, input line, lifecycle
 ├── Agent      conversation loop (phase 1: mock echo; phase 2: LLM)
 ├── ANSITerm   stdlib `term`: raw mode, escape decoding, resize signals
 └── Tools      (phase 3: file/shell tools behind confirmations)
```

- `aslaccoder/render/` — pure, tested screen logic: word wrap, input-line
  editing state, full-screen ANSI composition. No I/O; unit tested.
- The TUI renders the whole screen per update and flushes each write
  (`OutStream` is buffered). Degenerate terminal sizes (non-tty stdin) are
  ignored rather than blanking the screen.
- Messages cross actor boundaries as `val`/`iso`; the agent's conversation
  history will be append-only to exploit server-side prompt/KV caching.

## Roadmap

1. **Phase 1 (done)** — TUI core, clean shutdown.
2. **Phase 2 (done)** — LLM client: OpenAI-compatible chat completions with
   SSE streaming (`http_client` + `json`, stdlib), multi-turn append-only
   loop, Esc-to-cancel, reconnect on stale connections.
3. **Phase 3** — tools: file read/write/edit, search, directory listing,
   shell execution; confirmation prompts unless `--yolo`; workspace path
   jail (agent confined to `--cwd`). The SSE parser already accumulates
   tool-call fragments; execution is what's missing.
4 **SSL Implement** secure base url connection needed in order to connect
   to a baseURL. `ssl` is already in `net`, and `crypto` packages baked into 
   ponyc.
5. **Phase 4** — MCP client over stdio: connect to MCP servers (e.g. the
   `mcp/` server in this repo), expose their tools to the model.
6. **Phase 5** — session persistence in PostgreSQL via the local `aslasql`
   package (unix-socket conninfo), behind an opt-in flag. Nothing is
   cached by default: no session files, no response cache; the conversation
   lives in memory for the life of the process.

Local packages in this repo (used by later phases, resolved with `-p`,
never corral): `aslasql`, `dbquery`, `pgclient`, `ponypq`, `sqlgen`,
`unix_socket`, `mcp`.

## Tests

```bash
make test
```

Covers the pure render package: text truncation/splitting at codepoint
boundaries, word wrap (including UTF-8 and hard splits), input-line
editing and history, and screen composition.

## For upgrades
  Check for baked packages `base64`, `binary_codec`, `cli`, `constrained_types`,
  `files`, `format`, `iregex`, `itertools`, `math`, `init`, `random`, `runtime_info`,
  `runtime_tracing`, `signals`, `strings`, `term`, `time`, `uri`. `builtin`.
