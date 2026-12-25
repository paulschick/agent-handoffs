# Sourced by each test file. Every test_* function runs in its own subshell with an empty temporary home.
set -u
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
HANDOFF=$ROOT/plugins/handoff/skills/handoff/scripts/handoff.sh
NL=$'\n'
unset XDG_CONFIG_HOME CDPATH
for v in $(env | sed -n 's/^\(GIT_[A-Z_]*\)=.*/\1/p'); do unset "$v"; done
export GIT_CONFIG_NOSYSTEM=1

fail() { echo "  $*" >&2; exit 1; }
eq() { [ "$1" = "$2" ] || fail "${3:-values differ}: expected [$2], got [$1]"; }
has() { case $1 in *"$2"*) ;; *) fail "${3:-missing text}: expected [$2] in [$1]" ;; esac; }
hasnt() { case $1 in *"$2"*) fail "${3:-unwanted text}: found [$2] in [$1]" ;; esac; }

# Runs the script. Leaves its output in OUT, its errors in ERR and its exit status in CODE.
h() {
  OUT=$("$BASH" "$HANDOFF" "$@" 2> "$TMP/err")
  CODE=$?
  ERR=$(cat "$TMP/err")
}
ok() { h "$@"; [ $CODE -eq 0 ] || fail "handoff $1 exited $CODE: $ERR"; }
bad() { h "$@"; [ $CODE -ne 0 ] || fail "handoff $1 should have failed, printed: $OUT"; }

# save_ok <thread> [next] [body]
save_ok() { ok save "$1" <<< "next: ${2:-Do the next thing.}$NL$NL${3:-# Body}"; }

# A config and a plain folder store, as setup would leave them.
plain_store() {
  STORE=$HOME/store
  mkdir -p "$STORE" "$HOME/.config/handoff"
  echo "dir=$STORE" > "$HOME/.config/handoff/config"
}

g() { git -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@"; }
# repo <path> [origin-url]: a repository with one commit on main
repo() {
  mkdir -p "$1"
  git -C "$1" init -q
  git -C "$1" symbolic-ref HEAD refs/heads/main
  g -C "$1" commit -q --allow-empty -m first
  [ -z "${2:-}" ] || git -C "$1" remote add origin "$2"
}
tree() { (cd "$1" && find . -type f ! -path './.git/*' ! -path './.git-off/*' | sort); }

run_tests() {
  local t status=0 log
  log=$(mktemp)
  for t in $(declare -F | sed -n 's/^declare -f \(test_.*\)/\1/p'); do
    if (
      TMP=$(cd "$(mktemp -d)" && pwd -P)
      trap 'chmod -R u+w "$TMP"; rm -rf "$TMP"' EXIT
      export HOME=$TMP/home
      mkdir "$HOME" && cd "$HOME" || exit 1
      "$t"
    ) > "$log" 2>&1; then
      echo "ok   $t"
    else
      echo "FAIL $t"
      cat "$log"
      status=1
    fi
  done
  rm -f "$log"
  exit $status
}
