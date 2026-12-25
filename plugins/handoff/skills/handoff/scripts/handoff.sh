#!/usr/bin/env bash
# Saves, lists and finishes handoff threads. Must run on bash 3.2 with either BSD or GNU tools.
set -u
export LC_ALL=C
umask 077
# A git hook sets these, and they would point every git call here at the wrong repository.
unset CDPATH GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR GIT_OBJECT_DIRECTORY GIT_PREFIX GIT_NAMESPACE \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_LITERAL_PATHSPECS GIT_GLOB_PATHSPECS GIT_NOGLOB_PATHSPECS GIT_ICASE_PATHSPECS

# In a partial clone, looking up a missing commit would otherwise fetch it from the network.
export GIT_NO_LAZY_FETCH=1

NOW=$(date -u +%s)
CONFIG=$HOME/.config/handoff/config
SEP=$'\037'
NL=$'\n'
TMP_FILE=
trap '[ -z "$TMP_FILE" ] || rm -f "$TMP_FILE"' EXIT
trap 'exit 130' INT TERM

die() { echo "handoff: $*" >&2; exit 1; }
warn() { echo "handoff: warning: $*" >&2; }
real() { (cd -P -- "$1" 2>/dev/null && pwd -P); }
lower() { tr '[:upper:]' '[:lower:]'; }

usage() {
  cat >&2 <<'USAGE'
usage: handoff.sh save <thread>    standard input: "next: <text>", a blank line, then the body
       handoff.sh list [--all]
       handoff.sh show <thread>
       handoff.sh done <thread>    standard input: the outcome, in one line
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

# The main checkout of the repository around the current directory. Fails outside git, or without git installed.
main_checkout() {
  local dir top
  dir=$(git rev-parse --git-dir 2>/dev/null) || return 1
  if [ "$(real "$dir")" = "$(real "$(git rev-parse --git-common-dir)")" ]; then
    top=$(git rev-parse --show-toplevel 2>/dev/null)
  fi
  # In a linked worktree the first entry of this list is the main one, or the bare repository.
  [ -n "${top:-}" ] || top=$(git worktree list --porcelain | sed -n '1s/^worktree //p')
  real "$top" || echo "$top"
}

# Sets MAIN (main checkout, or the current directory without git), BRANCH, HEAD_ID and PROJECT.
load_project() {
  BRANCH='' HEAD_ID='' PROJECT=''
  if MAIN=$(main_checkout); then
    BRANCH=$(git symbolic-ref --short -q HEAD)
    HEAD_ID=$(git rev-parse --short --verify -q HEAD)
    PROJECT=$(name_from_url "$(git config --get remote.origin.url)")
  else
    MAIN=$(real .) || die "the current directory no longer exists"
  fi
  [ -n "$PROJECT" ] || PROJECT=$(name_from_path "$MAIN")
  case $PROJECT in .git | .git-off | .history) PROJECT=_$PROJECT ;; esac
}

# The last two parts of the URL. SSH and HTTPS forms of one URL give the same name.
name_from_url() {
  printf '%s\n' "$1" | sed -e 's|[?#].*||' -e 's|:|/|g' -e 's|//*$||' -e 's|\.git$||' |
    awk -F/ '{ n = 0; for (i = 1; i <= NF; i++) if ($i != "" && $i != "." && $i != "..") p[++n] = $i
               if (n > 1) print p[n-1] "__" p[n]; else print p[n] }' | lower
}

# The path relative to home, or the full path outside it, with / written as __
name_from_path() {
  local home path=$1 name
  home=$(real "$HOME")
  case $path in
    "$home") path=_home ;;
    / | //) path=_root ;;
    "$home"/*) path=${path#"$home"/} ;;
    *) path=${path#/} ;;
  esac
  name=$(printf '%s' "$path" | tr '\n' '-' | sed 's|/|__|g' | lower)
  # File systems limit a name to 255 bytes.
  [ ${#name} -le 200 ] || name=${name:0:180}-$(printf '%s' "$path" | cksum | cut -d' ' -f1)
  printf '%s\n' "$name"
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
      case $project in */* | .git | .git-off | .history) die "not a thread: $arg" ;; esac
      valid_name "${base%.md}" && [ "$base" != "${base%.md}" ] || die "not a thread: $arg"
      THREAD=$parent/$base
      [ -f "$THREAD" ] || die "no such thread: $arg"
      ;;
    *)
      valid_name "$arg" || die "bad thread name '$arg': use lowercase letters, digits and hyphens, at most 100"
      THREAD=$STORE/$PROJECT/$arg.md
      [ -e "$THREAD" ] || find_adopted "$arg"
      ;;
  esac
  [ ! -L "$THREAD" ] || die "refusing to follow a symlink: $THREAD"
}

# A thread of this name in another project folder, saved from this same directory
find_adopted() {
  local file found=
  while IFS= read -r file; do
    [ "${file##*/}" = "$1.md" ] || continue
    [ -z "$found" ] || die "more than one thread is named $1. Pass a path:$NL  $found$NL  $file"
    found=$file
  done < <(adopted_files)
  [ -z "$found" ] || THREAD=$found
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

# claim <folder> <name>: creates an empty <name>.md, or <name>-2.md and so on, and sets CLAIMED to it.
claim() {
  local n=1 file=$1/$2.md
  # With noclobber the shell creates the file only if nothing has that name, even when two sessions try at once.
  until (set -C; : > "$file") 2>/dev/null; do
    [ -e "$file" ] || [ -L "$file" ] || die "cannot write in $1"
    n=$((n + 1)) file=$1/$2-$n.md
  done
  CLAIMED=$file
}

store_has_git() { [ -e "$STORE/.git" ] && git --version > /dev/null 2>&1; }

# Naming .git here stops git from ever finding a repository around the store instead.
store_git() {
  (cd "$STORE" && GIT_TERMINAL_PROMPT=0 git --git-dir="$STORE/.git" --work-tree="$STORE" \
    -c core.excludesFile=/dev/null -c core.autocrlf=false -c commit.gpgSign=false "$@" < /dev/null)
}

try_commit() {
  local message=$1
  store_git add -A -- . ':(exclude,glob)**/.tmp.*' ':(exclude,glob)**/.DS_Store' || return 1
  ! store_git diff --cached --quiet || return 0
  set --
  [ -n "$(store_git config user.name)" ] || set -- "$@" -c user.name=handoff
  [ -n "$(store_git config user.email)" ] || set -- "$@" -c user.email=handoff@localhost
  # When another session commits these files first, there is nothing left to commit, and that is fine.
  store_git "$@" commit -q -m "$message" || store_git diff --cached --quiet
}

# Commits everything in the store, so it also picks up what an earlier failed commit missed.
commit_store() {
  local error tries=0
  store_has_git || return 0
  until error=$(try_commit "$1" 2>&1); do
    tries=$((tries + 1))
    # Another session may be committing at this moment.
    case $error in *[Ll]ock*) [ $tries -lt 40 ] && sleep 0.1 && continue ;; esac
    warn "the store commit failed, and the next save will retry it: $(printf '%s' "$error" | head -n 1)"
    return 1
  done
}

# Copies the current version to .history, unless the store's git already has it.
keep_version() {
  local project=${THREAD%/*} folder
  [ -f "$THREAD" ] || return 0
  if store_has_git && ! store_git status --porcelain -- "$THREAD" 2>&1 | grep -q .; then return 0; fi
  folder=$STORE/.history/${project##*/}
  mkdir -p "$folder" || die "nothing saved. Cannot create $folder"
  claim "$folder" "$(basename "$THREAD" .md)-$(date -u +%Y%m%dT%H%M%SZ)"
  cat "$THREAD" > "$CLAIMED" || die "nothing saved. Cannot write $CLAIMED"
}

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
  keep_version
  mv -f "$TMP_FILE" "$THREAD" || die "cannot write $THREAD"
  TMP_FILE=
  echo "saved $THREAD"
  commit_store "save ${THREAD#"$STORE"/}" || true
}

cmd_done() {
  [ $# -eq 1 ] || usage
  local outcome lines folder now end
  load_store
  load_project
  find_thread "$1"
  case $THREAD in */done/*) die "already finished: $THREAD" ;; esac
  [ -f "$THREAD" ] || die "no open thread named '$1' in $PROJECT. Run list to see the threads"

  outcome=$(cat)
  lines=$(printf '%s\n' "$outcome" | secret_lines)
  [ -z "$lines" ] || die "not finished. The outcome looks like it holds a secret on line: $lines"
  outcome=$(trim "$(printf '%s' "$outcome" | tr '\n' ' ')")
  [ -n "$outcome" ] || die "not finished. Give the outcome in one line on standard input"

  folder=${THREAD%/*}/done
  mkdir -p "$folder" || die "cannot create $folder"
  [ "$(real "$folder")" = "$folder" ] || die "refusing to follow a symlink: $folder"
  now=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  end=$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { print NR; exit }' "$THREAD")
  TMP_FILE=$(mktemp "$folder/.tmp.XXXXXX") || die "cannot write in $folder"
  {
    if [ -n "$end" ]; then head -n $((end - 1)) "$THREAD" | sed -e '/^closed:/d' -e '/^outcome:/d'; else echo ---; fi &&
      printf 'closed: %s\noutcome: %s\n' "$now" "$outcome" &&
      if [ -n "$end" ]; then tail -n +"$end" "$THREAD"; else echo --- && cat "$THREAD"; fi
  } > "$TMP_FILE" || die "cannot write in $folder"
  claim "$folder" "${now%%T*}-$(basename "$THREAD" .md)"
  mv -f "$TMP_FILE" "$CLAIMED" || die "cannot write $CLAIMED"
  TMP_FILE=
  rm -f "$THREAD" || die "saved $CLAIMED, but cannot remove $THREAD"
  echo "finished $CLAIMED"
  commit_store "finish ${THREAD#"$STORE"/}" || true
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
  local s=$((NOW - $(epoch "$1")))
  if [ -z "$1" ]; then echo "save time unknown"
  elif [ $s -lt 60 ]; then echo "saved just now"
  elif [ $s -lt 3600 ]; then echo "saved $((s / 60))m ago"
  elif [ $s -lt 86400 ]; then echo "saved $((s / 3600))h ago"
  else echo "saved $((s / 86400))d ago"; fi
}

# Sets DEFAULT to the default branch's ref in <dir>, or to nothing. Keeps the answer for the next thread.
load_default() {
  local ref
  [ "$1" != "${DEFAULT_DIR:-}" ] || return 0
  DEFAULT_DIR=$1 DEFAULT=
  for ref in "$(git -C "$1" symbolic-ref -q refs/remotes/origin/HEAD)" refs/heads/main refs/heads/master; do
    if [ -n "$ref" ] && git -C "$1" rev-parse -q --verify "$ref^{commit}" > /dev/null; then DEFAULT=$ref; return; fi
  done
}

# load_flags <dir> <branch> <head> <saved>: sets FLAGS to the signs that a thread may be out of date.
load_flags() {
  local dir=$1 branch=$2 head=$3 saved=$4 ahead
  FLAGS=
  case $head in *[!0-9a-f]*) head='' ;; esac
  if [ -n "$dir" ] && [ ! -d "$dir" ]; then
    FLAGS='FOLDER MISSING'
  elif [ -n "$dir" ] && [ -n "$head" ] && git -C "$dir" rev-parse --git-dir > /dev/null 2>&1; then
    if ! git -C "$dir" cat-file -e "$head^{commit}" 2> /dev/null; then
      FLAGS='COMMIT MISSING'
    elif [ -n "$branch" ]; then
      load_default "$dir"
      case $DEFAULT in
        '' | "refs/heads/$branch" | "refs/remotes/origin/$branch") ;;
        *) ! git -C "$dir" merge-base --is-ancestor "$head" "$DEFAULT" || FLAGS=MERGED ;;
      esac
    fi
    if [ -n "$branch" ] && ! git -C "$dir" show-ref -q --verify "refs/heads/$branch"; then
      FLAGS="BRANCH GONE${FLAGS:+, $FLAGS}"
    elif [ -n "$branch" ] && [ "$FLAGS" != 'COMMIT MISSING' ]; then
      ahead=$(git -C "$dir" rev-list --count "$head..refs/heads/$branch" --)
      [ "$ahead" = 0 ] || FLAGS="${FLAGS:+$FLAGS, }+$ahead COMMITS"
    fi
  fi
  if [ -n "$saved" ] && [ $((NOW - $(epoch "$saved"))) -gt $((14 * 86400)) ]; then FLAGS="${FLAGS:+$FLAGS, }OLD"; fi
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

open_files() {
  local file
  for file in "$1"/*.md; do
    if [ -f "$file" ] && [ ! -L "$file" ]; then printf '%s\n' "$file"; fi
  done
}

# Every folder in the store that holds a project. Names can start with a dot, as in .config__app.
project_dirs() {
  local dir
  for dir in "$STORE"/* "$STORE"/.*; do
    case ${dir##*/} in . | .. | .git | .git-off | .history) continue ;; esac
    if [ -d "$dir" ] && [ ! -L "$dir" ]; then printf '%s\n' "$dir"; fi
  done
}

# Open threads in other project folders whose dir is MAIN, such as those saved before a remote was added
adopted_files() {
  local project file dir last='' last_real=''
  project_dirs | while IFS= read -r project; do
    [ "$project" = "$STORE/$PROJECT" ] || open_files "$project"
  done | tr '\n' '\0' | xargs -0 awk -v s="$SEP" '
    FNR == 1 { head = ($0 == "---"); next }
    head && $0 == "---" { head = 0 }
    head && index($0, "dir: ") == 1 { print substr($0, 6) s FILENAME; head = 0 }' /dev/null | sort |
    while IFS=$SEP read -r dir file; do
      if [ "$dir" != "$last" ]; then last=$dir last_real=$(real "$dir"); fi
      if [ "$dir" = "$MAIN" ] || [ "$last_real" = "$MAIN" ]; then printf '%s\n' "$file"; fi
    done
}

print_threads() {
  local saved file dir branch head next name
  while IFS=$SEP read -r saved file dir branch head next; do
    name=${file##*/}
    load_flags "$dir" "$branch" "$head" "$saved"
    printf '\n%s (%s)%s\n' "${name%.md}" "$(age "$saved")" "${FLAGS:+ [$FLAGS]}"
    printf '  next: %s\n  file: %s\n' "${next:-not recorded}" "$file"
  done
}

count() { if [ "$1" -eq 1 ]; then echo "1 open thread"; else echo "$1 open threads"; fi; }

list_all() {
  local dir file any=
  while IFS= read -r dir; do
    set --
    while IFS= read -r file; do set -- "$@" "$file"; done < <(open_files "$dir")
    [ $# -gt 0 ] || continue
    [ -z "$any" ] || echo
    any=1
    echo "${dir##*/}: $(count $#)"
    read_threads "$@" | print_threads
  done < <(project_dirs)
  [ -n "$any" ] || echo "no open threads in any project"
}

cmd_list() {
  local file
  load_store
  case $# in
    0) ;;
    1) [ "$1" = --all ] || usage; list_all; return ;;
    *) usage ;;
  esac
  load_project
  while IFS= read -r file; do set -- "$@" "$file"; done < <(open_files "$STORE/$PROJECT"; adopted_files)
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
  printf 'file: %s\n' "$THREAD"
  case $THREAD in
    */done/*) echo 'flags: finished' ;;
    *) load_flags "$(field "$THREAD" dir)" "$(field "$THREAD" branch)" "$(field "$THREAD" head)" "$(field "$THREAD" saved)"
      echo "flags: ${FLAGS:-none}" ;;
  esac
  echo
  cat "$THREAD"
}

command=${1:-}
[ $# -eq 0 ] || shift
case $command in
  save) cmd_save "$@" ;;
  list) cmd_list "$@" ;;
  show) cmd_show "$@" ;;
  done) cmd_done "$@" ;;
  *) usage ;;
esac
