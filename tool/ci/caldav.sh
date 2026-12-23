#!/usr/bin/env bash
# Runs the CLI's CalDAV test against Radicale. Needs "pip install radicale".
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
python=${PYTHON:-python3}
data=$(mktemp -d)
port=${PORT:-5232}
printf 'ada:secret\n' > "$data/users"
collection="$data/collections/collection-root/ada/calendar"
mkdir -p "$collection"
printf '{"tag":"VCALENDAR","D:displayname":"Kalender","C:supported-calendar-component-set":"VEVENT,VTODO"}' \
  > "$collection/.Radicale.props"
native() { if command -v cygpath > /dev/null; then cygpath -m "$1"; else echo "$1"; fi; }
"$python" -m radicale \
  --server-hosts "127.0.0.1:$port" \
  --auth-type htpasswd \
  --auth-htpasswd-filename "$(native "$data/users")" \
  --auth-htpasswd-encryption plain \
  --storage-filesystem-folder "$(native "$data/collections")" \
  > "$data/log" 2>&1 &
server=$!
trap 'kill $server; rm -rf "$data"' EXIT
for _ in $(seq 50); do
  curl -s -o /dev/null "http://127.0.0.1:$port/" && break
  sleep 0.2
done
cd "$root/packages/crispoffice_cli"
CRISPOFFICE_TEST_CALDAV="http://127.0.0.1:$port/ada/" \
  "${DART:-dart}" test test/caldav_server_test.dart \
  || { tail -50 "$data/log"; exit 1; }
