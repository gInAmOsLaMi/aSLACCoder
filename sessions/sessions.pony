"""
# Sessions Package

Opt-in conversation persistence for aSLACCoder, in PostgreSQL.

`SessionStore` connects through aslasql (libpq over the unix socket when
the conninfo says so), ensures two tables exist, and then either resumes
the most recent session for the workspace or starts a new one. From then
on every conversation message is appended as a row; the agent restores
history from the rows at startup.

Persistence is opt-in: nothing touches the database unless `--db-url` is
given, and the conversation stays in memory for the life of the process
otherwise.

Every value-carrying query binds its values through the extended protocol
($1, $2, ...), so libpq does the quoting — no SQL-literal escaping at the
call site, and a None value binds SQL NULL.
"""