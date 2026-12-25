#!/usr/bin/env bash
# Saves and lists handoff threads. Must run on bash 3.2 with either BSD or GNU tools.
set -u
export LC_ALL=C
umask 077
# A git hook sets these, and they would point every git call here at the wrong repository.
unset CDPATH GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_PREFIX GIT_NAMESPACE

CONFIG=$HOME/.config/handoff/config
SEP=$'\037'
TMP_FILE=
trap '[ -z "$TMP_FILE" ] || rm -f "$TMP_FILE"' EXIT
trap 'exit 130' INT TERM

die() { echo "handoff: $*" >&2; exit 1; }
real() { (cd -P -- "$1" 2>/dev/null && pwd -P); }
lower() { tr '[:upper:]' '[:lower:]'; }

usage() {
  cat >&2 <<'USAGE'
usage: handoff.sh save <thread>    standard input: "next: <text>", a blank line, then the body
       handoff.sh list
       handoff.sh show <thread>
<thread> is a thread name or a path that list printed.
USAGE
  exit 2
}

load_store() {
  [ -f "$CONFIG" ] || die "not set up on this machine. Run setup first: /handoff setup"
  local dir
  dir=$(sed -n 's/^dir=//p' "$CONFIG" | head -n 1)
  [ -n "$dir" ] || die "no dir= line in $CONFIG. Run setup again: /handoff setup"
  STORE=$(real "$dir") || die "the store folder $dir does not exist. Restore it, or run setup again: /handoff setup"
}

# Sets MAIN (main checkout, or the current directory without git), BRANCH, HEAD_ID and PROJECT.
load_project() {
  local url
  HERE=$(pwd -P)
  MAIN=$HERE BRANCH='' HEAD_ID=''
  url=$(git config --get remote.origin.url 2>/dev/null) || die "this directory has no origin remote"
  MAIN=$(git rev-parse --show-toplevel 2>/dev/null)
  BRANCH=$(git symbolic-ref --short -q HEAD)
  HEAD_ID=$(git rev-parse --short --verify -q HEAD)
  PROJECT=$(name_from_url "$url")
}

# The last two parts of the URL. SSH and HTTPS forms of one URL give the same name.
name_from_url() {
  printf '%s\n' "$1" | sed -e 's|[?#].*||' -e 's|:|/|g' -e 's|//*$||' -e 's|\.git$||' |
    awk -F/ '{ n = 0; for (i = 1; i <= NF; i++) if ($i != "" && $i != "." && $i != "..") p[++n] = $i
               if (n > 1) print p[n-1] "__" p[n]; else print p[n] }' | lower
}

valid_name() {
  case $1 in '' | -* | *[!a-z0-9-]*) return 1 ;; esac
  [ ${#1} -le 100 ]
}

# Sets THREAD to the file for a thread name or a path. For a new name, the file does not exist yet.
find_thread() {
  local arg=$1 parent base project
  case $arg in
    */*)
      base=${arg##*/}
      parent=$(real "${arg%/*}/") || die "no such thread: $arg"
      project=${parent#"$STORE"/}
      project=${project%/done}
      case $parent/ in "$STORE"/?*) ;; *) die "outside the store $STORE: $arg" ;; esac
      case $project in */* | .git | .git-off | .history | done) die "not a thread: $arg" ;; esac
      valid_name "${base%.md}" && [ "$base" != "${base%.md}" ] || die "not a thread: $arg"
      THREAD=$parent/$base
      [ -f "$THREAD" ] || die "no such thread: $arg"
      ;;
    *)
      valid_name "$arg" || die "bad thread name '$arg': use lowercase letters, digits and hyphens, at most 100"
      THREAD=$STORE/$PROJECT/$arg.md
      ;;
  esac
  [ ! -L "$THREAD" ] || die "refusing to follow a symlink: $THREAD"
}

# field <file> <name>: one value from the thread's front matter
field() {
  awk -v key="$2:" '
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    index($0, key) == 1 { v = substr($0, length(key) + 1); sub(/^ /, "", v); print v; exit }' "$1"
}

SECRETS='-----BEGIN [A-Z0-9 ]*PRIVATE KEY'
SECRETS=$SECRETS'|(^|[^A-Za-z0-9])((AKIA|ASIA)[A-Z0-9]{16}'
SECRETS=$SECRETS'|gh[pousr]_[A-Za-z0-9]{20}|github_pat_[A-Za-z0-9_]{20}'
SECRETS=$SECRETS'|xox[a-z]-[A-Za-z0-9-]{10}|xapp-[A-Za-z0-9-]{10}'
SECRETS=$SECRETS'|sk-(ant|proj|svcacct|admin)-[A-Za-z0-9_-]{10}|sk-[A-Za-z0-9]{20})'

# Reads text on standard input. Prints the line numbers that look like secrets, never the text.
secret_lines() { grep -anE -e "$SECRETS" | cut -d: -f1 | tr '\n' ' ' | sed 's/ $//'; }

trim() { printf '%s' "$1" | tr -d '\r' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'; }

cmd_save() {
  [ $# -eq 1 ] || usage
  local first='' second='' body next lines dir pdir
  load_store
  load_project
  find_thread "$1"
  case $THREAD in */done/*) die "this thread is finished: $THREAD" ;; esac

  # The extra x keeps trailing newlines, which $(...) would drop.
  IFS= read -r first
  IFS= read -r second
  body=$(cat; printf x)
  body=${body%x}
  case $first in next:*) next=$(trim "${first#next:}") ;; *) next='' ;; esac
  [ -n "$next" ] || die "nothing saved. The first line must be 'next: <what to do next>'"
  [ -z "$(trim "$second")" ] || die "nothing saved. The second line must be blank, and the body starts on the third"
  case $body in *[![:space:]]*) ;; *) die "nothing saved. The body is empty" ;; esac
  lines=$({ printf '%s\n\n' "$first"; printf '%s' "$body"; } | secret_lines)
  [ -z "$lines" ] || die "nothing saved. The input looks like it holds a secret on line: $lines. Remove it and save again"

  pdir=${THREAD%/*}
  mkdir -p "$pdir" || die "cannot create $pdir"
  [ "$(real "$pdir")" = "$pdir" ] || die "refusing to follow a symlink: $pdir"
  dir=
  [ ! -f "$THREAD" ] || dir=$(field "$THREAD" dir)
  TMP_FILE=$(mktemp "$pdir/.tmp.XXXXXX") || die "cannot write in $pdir"
  {
    printf -- '---\nnext: %s\ndir: %s\n' "$next" "${dir:-$MAIN}" &&
      printf 'branch:%s\nhead:%s\n' "${BRANCH:+ $BRANCH}" "${HEAD_ID:+ $HEAD_ID}" &&
      printf 'saved: %s\n---\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" &&
      printf '%s' "$body"
  } > "$TMP_FILE" || die "cannot write in $pdir"
  mv -f "$TMP_FILE" "$THREAD" || die "cannot write $THREAD"
  TMP_FILE=
  echo "saved $THREAD"
}

# epoch <UTC time>: seconds, worked out here because BSD and GNU date read times in different ways.
epoch() {
  case $1 in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;;
    *) echo 0; return ;;
  esac
  local y=$((10#${1:0:4})) m=$((10#${1:5:2})) d=$((10#${1:8:2})) days
  if [ $m -le 2 ]; then y=$((y - 1)) m=$((m + 12)); fi
  days=$((365 * y + y / 4 - y / 100 + y / 400 + (153 * (m - 3) + 2) / 5 + d - 1 - 719468))
  echo $((days * 86400 + 10#${1:11:2} * 3600 + 10#${1:14:2} * 60 + 10#${1:17:2}))
}

age() {
  local s=$(($(date -u +%s) - $(epoch "$1")))
  if [ -z "$1" ]; then echo "save time unknown"
  elif [ $s -lt 60 ]; then echo "saved just now"
  elif [ $s -lt 3600 ]; then echo "saved $((s / 60))m ago"
  elif [ $s -lt 86400 ]; then echo "saved $((s / 3600))h ago"
  else echo "saved $((s / 86400))d ago"; fi
}

# Prints saved, file, dir, branch, head and next for each file, newest first.
read_threads() {
  [ $# -gt 0 ] || return 0
  awk -v s="$SEP" '
    function flush() { if (file != "") print f["saved"] s file s f["dir"] s f["branch"] s f["head"] s f["next"] }
    FNR == 1 { flush(); split("", f); file = FILENAME; head = ($0 == "---"); next }
    head && $0 == "---" { head = 0 }
    head && (i = index($0, ":")) { v = substr($0, i + 1); sub(/^ /, "", v); f[substr($0, 1, i - 1)] = v }
    END { flush() }' "$@" | sort -r
}

print_threads() {
  local saved file _dir _branch _head next name
  while IFS=$SEP read -r saved file _dir _branch _head next; do
    name=${file##*/}
    printf '\n%s (%s)\n  next: %s\n  file: %s\n' "${name%.md}" "$(age "$saved")" "${next:-not recorded}" "$file"
  done
}

count() { if [ "$1" -eq 1 ]; then echo "1 open thread"; else echo "$1 open threads"; fi; }

cmd_list() {
  [ $# -eq 0 ] || usage
  local f
  load_store
  load_project
  set --
  for f in "$STORE/$PROJECT"/*.md; do
    if [ -f "$f" ] && [ ! -L "$f" ]; then set -- "$@" "$f"; fi
  done
  if [ $# -eq 0 ]; then echo "$PROJECT: no open threads"; return; fi
  echo "$PROJECT: $(count $#)"
  read_threads "$@" | print_threads
}

cmd_show() {
  [ $# -eq 1 ] || usage
  load_store
  load_project
  find_thread "$1"
  [ -f "$THREAD" ] || die "no open thread named '$1' in $PROJECT. Run list to see the threads"
  printf 'file: %s\n\n' "$THREAD"
  cat "$THREAD"
}

command=${1:-}
[ $# -eq 0 ] || shift
case $command in
  save) cmd_save "$@" ;;
  list) cmd_list "$@" ;;
  show) cmd_show "$@" ;;
  *) usage ;;
esac
