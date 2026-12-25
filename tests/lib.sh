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
# A rejection has a message of its own, which a crash does not.
bad() {
  h "$@"
  [ $CODE -ne 0 ] || fail "handoff $1 should have failed, printed: $OUT"
  case $ERR in "handoff: "* | "usage: "*) ;; *) fail "handoff $1 crashed: $ERR" ;; esac
}

# Makes every commit in the store fail, whoever runs the tests: git cannot write its message file over a folder.
block_commits() { rm -f "$STORE/.git/COMMIT_EDITMSG"; mkdir "$STORE/.git/COMMIT_EDITMSG"; }

# save_ok <thread> [next] [body]
save_ok() { ok save "$1" <<< "next: ${2:-Do the next thing.}$NL$NL${3:-# Body}"; }

# A config and a plain folder store, as setup would leave them.
plain_store() {
  STORE=$HOME/store
  mkdir -p "$STORE" "$HOME/.config/handoff"
  echo "dir=$STORE" > "$HOME/.config/handoff/config"
}

git_store() { plain_store; git -C "$STORE" init -q; }
commits() { git -C "$STORE" rev-list --count HEAD 2>/dev/null || echo 0; }
clean() { eq "$(git -C "$STORE" status --porcelain)" "" "store has uncommitted files"; }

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

run_one() {
  if (
    # In bash 3.2 cd "" stays where it is, and the trap would then delete the current directory.
    TMP=$(mktemp -d) && [ -n "$TMP" ] && TMP=$(cd "$TMP" && pwd -P) && [ -n "$TMP" ] || exit 1
    trap 'chmod -R u+w "$TMP"; rm -rf "$TMP"' EXIT
    export HOME=$TMP/home
    mkdir "$HOME" && cd "$HOME" || exit 1
    "$1"
  ) > "$logs/$1" 2>&1; then
    echo "ok   $1"
  else
    printf 'FAIL %s\n%s\n' "$1" "$(cat "$logs/$1")"
    touch "$logs/failed"
  fi
}

# Four tests at a time, so that a slow file does not hold up the run.
run_tests() {
  local t n=0
  logs=$(mktemp -d) || exit 1
  for t in $(declare -F | sed -n 's/^declare -f \(test_.*\)/\1/p'); do
    run_one "$t" &
    n=$((n + 1))
    [ $((n % 4)) -ne 0 ] || wait
  done
  wait
  [ ! -e "$logs/failed" ]; n=$?
  rm -rf "$logs"
  exit $n
}
