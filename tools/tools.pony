"""
# Tools Package

Tool execution for aSLACCoder, confined to a workspace jail.

`ToolRunner` executes the tool calls the model requests: file reads and
writes, exact-string edits, directory listings, recursive search, and
shell commands. Every filesystem path is resolved against the workspace
and refused if it escapes; shell commands run with the workspace as their
working directory.

Path resolution is lexical (`..` is collapsed and the result must stay
inside the workspace). A symlink inside the workspace pointing outside is
not caught by the lexical check — creating one requires a confirmed
`run_command`, which is the gate for that risk.
"""
