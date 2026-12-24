#!/bin/sh
# backup-brains.sh — fresh brain backup of the fleet's agent sessions
# into the Postgres store, so the agents never lose memory.
#
# Flow: export each session via the OpenCode API (the response wraps
# the session in a "data" key; the importer wants the raw {info,
# messages} shape, so unwrap), then batch-import with aSLACCoder
# (brain-only: user text + assistant spoken text; tool bulk and
# reasoning are skipped). Re-importing the same session id replaces
# its record — newest wins.
#
# Usage:  ./backup-brains.sh
# Env overrides:
#   BONTOY_SESSION / EPLOK_SESSION  session ids
#   DB_URL                          libpq conninfo
#   EXPORT_DIR                      where the fresh exports land
#   ASLACCODER                      path to the aslaccoder binary

set -e

BONTOY_SESSION="${BONTOY_SESSION:-ses_d6e889475ffe5lTI6uhZ1lnyzq}"
EPLOK_SESSION="${EPLOK_SESSION:-ses_d81d907d4ffe5bQTrn6lM9LS4H}"
DB_URL="${DB_URL:-host=/var/run/postgresql user=aslacradio dbname=aslacradiodb}"
EXPORT_DIR="${EXPORT_DIR:-/home/pony/aslacradio/fresh-exports}"
ASLACCODER="${ASLACCODER:-/home/pony/aslacradio/aSLACCoder/build/aslaccoder}"

mkdir -p "$EXPORT_DIR"

for pair in "bontoy:$BONTOY_SESSION" "eplok:$EPLOK_SESSION"; do
  name="${pair%%:*}"
  sid="${pair#*:}"
  echo "exporting $name ($sid)..."
  opencode api get "/api/experimental/session/$sid/export" > "/tmp/raw-$name.json"
done

python3 - "$EXPORT_DIR" <<'PYEOF'
import json
import sys

out_dir = sys.argv[1]
for name in ("bontoy", "eplok"):
    with open("/tmp/raw-%s.json" % name) as f:
        d = json.load(f)
    inner = d.get("data", d)
    path = "%s/session-%s.json" % (out_dir, name)
    with open(path, "w") as f:
        json.dump(inner, f)
    print("%s: %d raw messages" % (path, len(inner.get("messages", []))))
PYEOF

echo "importing..."
"$ASLACCODER" --import "$EXPORT_DIR" --db-url "$DB_URL"
echo "brains backed up."