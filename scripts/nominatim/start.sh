#!/bin/bash
set -eu

# This volume belongs exclusively to Atlas. Never invalidate a pre-existing
# Postgres cluster that was not initialized by this wrapper.
db=/var/lib/postgresql/16/main
marker=/var/lib/postgresql/16/atlas-input
mkdir -p "$db"
if [ ! -s "$PBF_PATH" ]; then
  echo 'Atlas Nominatim error: select at least one region and apply it in Settings.' >&2
  exit 1
fi
if [ -e "$db/PG_VERSION" ] && [ ! -s "$marker" ]; then
  echo 'Atlas Nominatim error: refusing to replace an unmanaged database.' >&2
  exit 1
fi

# Check the actual bytes so a re-merge or a container recreation can safely
# reuse an identical dataset. The image sets import-finished only on success.
echo 'Atlas Nominatim checking input'
digest=$(sha256sum "$PBF_PATH")
if [ ! -f "$marker" ] || [ "$(cat "$marker")" != "$digest" ]; then
  rm -f "$db/import-finished"
  printf '%s\n' "$digest" > "$marker.tmp"
  mv "$marker.tmp" "$marker"
fi

# The image sets listen_addresses after it loads conf.d. The API only
# needs the local Unix socket.
sed -i "s/^listen_addresses.*/listen_addresses = ''/" /etc/postgresql/16/main/postgresql.conf

# The upstream Bash scripts enable xtrace and otherwise print credentials
# into the logs exposed in Settings. Gunicorn also needs a writable home.
export BASH_ENV=/app/atlas-bash-env
printf 'set +x\n' > "$BASH_ENV"
export HOME=/home/nominatim
exec /app/start.sh
