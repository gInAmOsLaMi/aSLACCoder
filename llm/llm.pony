"""
# LLM Package

OpenAI-compatible chat-completions client for aSLACCoder: message types,
streaming SSE parsing, and the connection actor.

The wire format follows the OpenAI chat completions API (`/chat/completions`
with `stream: true`), which Ollama, vLLM, llama.cpp server, OpenRouter, and
OpenAI all implement. Responses are streamed: content deltas are forwarded
as they arrive, and tool-call fragments are accumulated into complete
`LlmToolCall`s at the end of the turn.
"""
