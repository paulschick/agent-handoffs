#!/bin/bash
# Runs shellcheck and looks for characters that a US keyboard cannot type. Usage: /bin/bash tests/lint.sh
set -u
cd "$(dirname "$0")/.." || exit 1
status=0

shellcheck -S warning plugins/handoff/skills/handoff/scripts/*.sh || status=1
# SC1010 takes the script's own "done" command for the end of a loop.
shellcheck -s bash -S warning -e SC1010 tests/*.sh || status=1

LC_ALL=C git grep -In "[^ -~$(printf '\t')]"
case $? in
  0) echo "lint: the lines above have characters that are hard to type" >&2; status=1 ;;
  1) ;;
  *) echo "lint: git grep failed" >&2; status=1 ;;
esac

[ $status -ne 0 ] || echo "lint: ok"
exit $status
