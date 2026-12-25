#!/bin/bash
# Runs every tests/test-*.sh at the same time. Usage: /bin/bash tests/run.sh [name...]
set -u
here=$(cd "$(dirname "$0")" && pwd)
logs=$(mktemp -d) || exit 1
trap 'rm -rf "$logs"' EXIT

if [ $# -eq 0 ]; then
  set -- "$here"/test-*.sh
else
  for name; do set -- "$@" "$here/test-$name.sh"; shift; done
fi

pids=
for file; do
  "$BASH" "$file" > "$logs/$(basename "$file").log" 2>&1 &
  pids="$pids $!"
done
status=0
for pid in $pids; do wait "$pid" || status=1; done
cat "$logs"/*.log
echo "bash $BASH_VERSION: $(cat "$logs"/*.log | grep -c '^ok ') passed, $(cat "$logs"/*.log | grep -c '^FAIL ') failed"
exit $status
