#!/bin/bash
# Fails if the plugin changed since a commit and its version was not raised. Installed copies update only when the
# version changes. Usage: /bin/bash tests/version-bump.sh <commit>
set -u
cd "$(dirname "$0")/.." || exit 1
base=${1:-}
manifest=plugins/handoff/.claude-plugin/plugin.json

# The first push of a branch has no earlier commit, and a force push can drop it.
if ! git rev-parse -q --verify "$base^{commit}" > /dev/null; then
  echo "version: no earlier commit to compare with, skipped"
  exit 0
fi

git diff --quiet "$base" HEAD -- plugins/handoff
case $? in
  0) echo "version: the plugin did not change"; exit 0 ;;
  1) ;;
  *) exit 1 ;;
esac

version() { sed -n 's/^ *"version": *"\([^"]*\)".*/\1/p'; }
old=$(git show "$base:$manifest" 2> /dev/null | version)
new=$(git show "HEAD:$manifest" | version)
if [ -z "$new" ] || [ "$new" = "$old" ] || [ "$(printf '%s\n' "$old" "$new" | sort -V | tail -n 1)" != "$new" ]; then
  echo "version: the plugin changed, so raise the version in $manifest (was '$old', is '$new')" >&2
  exit 1
fi
echo "version: raised from '$old' to '$new'"
