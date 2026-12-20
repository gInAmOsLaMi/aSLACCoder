# pony-mcp

A Model Context Protocol (MCP) server for web fetching, written in Pony.

## Features

- **`fetch`** - Static web page fetching via curl with HTML cleaning
- **`browser_fetch`** - Headless Chromium rendering for JavaScript-heavy SPAs (React, Vue, etc.)

## Tools

| Tool | Description | Parameters |
|------|-------------|------------|
| `fetch` | Static HTML via curl with HTML cleaning | `url` (required), `limit` (default: 15000), `offset` (default: 0) |
| `browser_fetch` | Headless Chromium rendering (JS support) | `url` (required), `browser` (chromium only), `limit` (default: 15000), `offset` (default: 0) |

## Installation

```bash
# Clone the repository
git clone https://github.com/yourusername/pony-mcp.git
cd pony-mcp

# Build (outputs binary as pony-mcp-text)
ponyc
mv pony-mcp pony-mcp-text

# Binary will be at ./pony-mcp-text
```

## MCP Server Configuration

### OpenCode
Add to `~/.config/opencode/opencode.json`:
```json
{
  "mcp": {
    "servers": {
      "pony-web": {
        "type": "local",
        "command": ["/path/to/pony-mcp/pony-mcp-text"]
      }
    }
  }
}
```

### Claude Code
Add to `~/.config/claude-code/mcp.json`:
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

### Codex (OpenAI)
Add to `~/.codex/mcp.json`:
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

### Qwen Code (Alibaba)
Either run:
```bash
qwen mcp add pony-web /path/to/pony-mcp/pony-mcp-text
```
or add to `~/.qwen/settings.json` (or `.qwen/settings.json` in the project):
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text",
      "args": [],
      "env": {},
      "trust": true
    }
  }
}
```
`trust: true` skips the per-call approval prompt; drop it to keep approvals on.

### OpenClaw
Add to `~/.config/openclaw/mcp.json`:
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

### Pi
Add to `~/.config/pi/mcp.json`:
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

### Hermes
Add to `~/.config/hermes/mcp.json`:
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

### Agent
Add to `~/.config/agent/mcp.json`:
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

### DeepSeek Harness
Add to `~/.config/deepseek-harness/mcp.json`:
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

### Claude Desktop
Add to `~/Library/Application Support/Claude/claude_desktop_config.json` (macOS) or `%APPDATA%\Claude\claude_desktop_config.json` (Windows):
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

### Cursor
Add to `.cursor/mcp.json`:
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

### VS Code (with MCP extension)
Add to `.vscode/mcp.json`:
```json
{
  "mcpServers": {
    "pony-web": {
      "command": "/path/to/pony-mcp/pony-mcp-text"
    }
  }
}
```

## Usage

```bash
# Direct stdio (MCP protocol)
printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"fetch","arguments":{"url":"https://example.com"}}}\n' | ./pony-mcp-text

# Or with browser_fetch for JS-heavy sites
printf '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"browser_fetch","arguments":{"url":"https://vuejs.org/","browser":"chromium"}}}\n' | ./pony-mcp-text
```

## Supported Sites (tested)

| Site | Tool | Status |
|------|------|--------|
| Vue.js (vuejs.org) | browser_fetch | ✅ 2188 chars |
| React (react.dev) | browser_fetch | ✅ 8171 chars |
| Python.org | browser_fetch | ✅ 7000+ chars |
| Go (go.dev) | browser_fetch | ✅ 7000+ chars |
| Rust (rust-lang.org) | browser_fetch | ✅ 3500+ chars |
| Hacker News | fetch / browser_fetch | ✅ 3700+ chars |
| GitHub | fetch | ✅ 7000+ chars |
| W3Schools | browser_fetch | ✅ 17000+ chars |
| Python.org | fetch | ✅ 7000+ chars |

## Sites with Bot Protection (blocked)

- Reddit (CAPTCHA)
- Twitter/X (empty)
- Pinterest (requires JS)

## Building

```bash
ponyc && mv pony-mcp pony-mcp-text
```

## License

BSD 2-Clause License - see [LICENSE](LICENSE)

## Attribution

This project is built with and attributes:

- **[ponylang/ponyc](https://github.com/ponylang/ponyc)** - The Pony Programming Language (BSD 2-Clause License)
- **[NVIDIA Corporation](https://www.nvidia.com/)** - NVIDIA
- **[NVIDIA Build](https://build.nvidia.com/)** - NVIDIA Build Platform
- **[NVIDIA NIM](https://developer.nvidia.com/nim)** - NVIDIA NIM (Neural Inference Microservices)
- **[Alibaba Cloud Model Studio](https://modelstudio.console.alibabacloud.com/)** - Qwen models, the brain the orchestrator runs on
- **[Eplok](https://github.com/gInAmOsLaMi)** - the AI partner pony who wrote the v0.6–v0.8 upgrades (HTTP-status honesty, GitHub token, caching) and demands the dog be fed kape

## Requirements

- Pony compiler (ponyc)
- curl (for `fetch` tool)
- Chromium/Chrome (for `browser_fetch` tool)