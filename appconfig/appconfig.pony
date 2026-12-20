"""
# AppConfig Package

Persistent configuration for aSLACCoder: `~/.config/aslaccoder/config.json`.

The file holds the connection settings (base-url, model, api-key, cwd,
mcp, db-url, ca-bundle) so an ordinary run needs no flags. The merge
order is fixed: CLI flags win, then the file, then built-in defaults.
Keys a source does not provide fall through to the next one.

The file is optional. Missing is normal; present-but-broken is reported
on stderr and ignored — flags and defaults still apply.
"""