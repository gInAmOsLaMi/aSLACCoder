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
make test          # build and run the unit tests
make clean
```

Requires ponyc 0.78+ (uses the stdlib `term` package). No corral: local
packages are resolved with `ponyc -p` against the project root.

## Usage

```bash
./build/aslaccoder [--base-url URL] [--model NAME] [--api-key KEY] \
    [--cwd DIR] [--yolo]
```

| Flag | Meaning |
|------|---------|
| `--base-url` | OpenAI-compatible API base URL (default: `http://localhost:11434/v1`) |
| `--model` | model name |
| `--api-key` | API key |
| `--cwd` | project directory the agent works in |
| `--yolo` | skip confirmation prompts (not recommended) |

In the TUI: type and press Enter to send; Up/Down browse input history;
PageUp/PageDown scroll the conversation; Ctrl-C quits (restores the
terminal).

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

1. **Phase 1 (done)** — TUI core, mock agent, clean shutdown.
2. **Phase 2** — LLM client: OpenAI-compatible chat completions with SSE
   streaming (`http_client` + `json`, stdlib), multi-turn loop.
3. **Phase 3** — tools: file read/write/edit, search, directory listing,
   shell execution; confirmation prompts unless `--yolo`; workspace path
   jail (agent confined to `--cwd`).
4. **Phase 4** — MCP client over stdio: connect to MCP servers (e.g. the
   `mcp/` server in this repo), expose their tools to the model.
5. **Phase 5** — session persistence in PostgreSQL via the local `aslasql`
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
