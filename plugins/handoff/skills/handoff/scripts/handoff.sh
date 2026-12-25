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
       handoff.sh list [--all | --hook]
       handoff.sh show <thread>
       handoff.sh done <thread>    standard input: the outcome, in one line
       handoff.sh setup            shows the current setup
       handoff.sh setup --dir <path> --storage git|plain [--remote <url>|none] [--yes]
<thread> is a thread name or a path that list printed.
USAGE
  exit 2
}

config_dir() { [ ! -f "$CONFIG" ] || sed -n 's/^dir=//p' "$CONFIG" | head -n 1; }

load_store() {
  [ -f "$CONFIG" ] || die "not set up on this machine. Run setup first: /handoff setup"
  local dir
  dir=$(config_dir)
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

# The host and path of the URL, without scheme, user, password or port, so that SSH and HTTPS forms give the same name.
# With less than that, an unknown repository could share a name with the user's own and be shown its threads.
# The password goes first, because it can hold any of the characters that the rest looks for.
name_from_url() {
  folder_name "$(printf '%s' "$1" | tr '[:cntrl:]' '-' |
    sed -e 's|^\([^/]*//\)\{0,1\}[^/]*@|\1|' -e 's|[?#].*||' -e 's|^\([^/]*//[^/]*\):[0-9]*/|\1/|' -e 's|^[^/]*//||' \
      -e 's|:|/|g' -e 's|//*$||' -e 's|\.git$||' |
    awk -F/ '{ for (i = 1; i <= NF; i++) if ($i != "" && $i != "." && $i != "..") name = name (name == "" ? "" : "__") $i
               print name }' | lower)"
}

# The path relative to home, or the full path outside it, with / written as __
name_from_path() {
  local home path=$1
  home=$(real "$HOME")
  case $path in
    "$home") path=_home ;;
    / | //) path=_root ;;
    "$home"/*) path=${path#"$home"/} ;;
    *) path=${path#/} ;;
  esac
  folder_name "$path"
}

folder_name() {
  local name
  name=$(printf '%s' "$1" | tr '[:cntrl:]' '-' | sed 's|/|__|g' | lower)
  # File systems limit a name to 255 bytes.
  [ ${#name} -le 200 ] || name=$(shorten "$name" 180)-$(printf '%s' "$1" | cksum | cut -d' ' -f1)
  printf '%s\n' "$name"
}

# shorten <text> <bytes>: the start of a longer text, without half a UTF-8 character at the end
shorten() {
  local text=${1:0:$2}
  while case $text in *[$'\200'-$'\277']) true ;; *) false ;; esac; do text=${text%?}; done
  case $text in *[$'\300'-$'\377']) text=${text%?} ;; esac
  printf '%s' "$text"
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
      [ ! -L "$STORE/$PROJECT" ] || die "refusing to follow a symlink: $STORE/$PROJECT"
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

# Whether THREAD is in a done folder. A store or a project can itself be named done.
is_finished() { case ${THREAD%/*} in "$STORE"/*/done) return 0 ;; esac; return 1; }

# field <file> <name>: one value from the thread's front matter, or nothing if another session just moved the file
field() {
  awk -v key="$2:" '
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { exit }
    index($0, key) == 1 { v = substr($0, length(key) + 1); sub(/^ /, "", v); print v; exit }' "$1" 2>/dev/null
}

SECRETS='-----BEGIN [A-Z0-9 ]*PRIVATE KEY'
# A key can also follow an escape, such as \n or \u003d in a log, %3D in a URL, or a color code in terminal output.
SECRETS=$SECRETS'|(^|[^A-Za-z0-9]|\\(u[0-9A-Fa-f]{4}|x[0-9A-Fa-f]{2}|[a-z])|%[0-9A-Fa-f]{2}|\[[0-9;]*m)((AKIA|ASIA)[A-Z0-9]{16}'
SECRETS=$SECRETS'|gh[pousr]_[A-Za-z0-9]{20}|github_pat_[A-Za-z0-9_]{20}'
SECRETS=$SECRETS'|xox[a-z]-[A-Za-z0-9-]{10}|xapp-[A-Za-z0-9-]{10}'
SECRETS=$SECRETS'|sk-(ant|proj|svcacct|admin)-[A-Za-z0-9_-]{10}|sk-[A-Za-z0-9]{20})'

# Reads text on standard input. Prints the line numbers that look like secrets, never the text.
# Looks at the text with and without carriage returns, because one can split a key in two or sit right before it.
secret_lines() {
  local text
  text=$(cat)
  { printf '%s\n' "$text"; printf '%s\n' "$text" | tr -d '\r'; } |
    awk -v n="$(printf '%s\n' "$text" | wc -l)" '{ print (NR > n ? NR - n : NR) ":" $0 }' |
    grep -aE -e "$SECRETS" | cut -d: -f1 | sort -un | tr '\n' ' ' | sed 's/ $//'
}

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

# Naming .git here stops git from ever finding a repository around the store instead. The other settings keep the
# user's own ignore rules and signing, which are meant for code, away from the store. No hook or file monitor runs, not
# even one from the store itself: the user allowed this script to run without asking, not whatever .git names.
store_git() {
  (cd "$STORE" && GIT_TERMINAL_PROMPT=0 git --git-dir="$STORE/.git" --work-tree="$STORE" \
    -c core.excludesFile=/dev/null -c core.autocrlf=false -c commit.gpgSign=false \
    -c core.hooksPath=/dev/null -c core.fsmonitor=false "$@" < /dev/null)
}

# For commands that reach the remote. An agent cannot answer a prompt, and a remote may never answer at all, so this
# stops after 30 seconds. HANDOFF_PUSH_SECONDS changes that for the tests.
store_git_remote() {
  local ssh=${GIT_SSH_COMMAND:-$(store_git config core.sshCommand || echo ssh)} limit=${HANDOFF_PUSH_SECONDS:-30} pid
  # Job control gives git a process group of its own, so that its ssh or http helper is stopped with it.
  set -m
  GIT_SSH_COMMAND="$ssh -o BatchMode=yes -o ConnectTimeout=10 -o ControlMaster=no" store_git "$@" 2>&1 &
  pid=$!
  set +m
  trap 'kill -TERM -- "-$pid" 2>/dev/null; exit 130' INT TERM
  SECONDS=0
  while kill -0 "$pid" 2>/dev/null; do
    if [ "$SECONDS" -ge "$limit" ]; then
      kill -TERM -- "-$pid" 2>/dev/null
      sleep 0.2
      kill -KILL -- "-$pid" 2>/dev/null
      echo "no answer after $limit seconds"
      return 1
    fi
    sleep 0.1
  done
  wait "$pid"
}

remote_name() { store_git remote | grep -x origin || store_git remote | head -n 1; }

# The first line of an error, without any password that a URL in it holds
first_line() { printf '%s\n' "${1:-git gave no reason}" | head -n 1 | sed 's|://[^/ ]*@|://|g'; }

try_commit() {
  local message=$1
  store_git add -A -- . ':(exclude,glob)**/.tmp.*' ':(exclude,glob)**/.DS_Store' || return 1
  ! store_git diff --cached --quiet || return 0
  set --
  [ -n "$(store_git config user.name)" ] || set -- "$@" -c user.name=handoff
  [ -n "$(store_git config user.email)" ] || set -- "$@" -c user.email=handoff@localhost
  store_git "$@" commit -q -m "$message"
}

# Commits everything in the store, so it also picks up what an earlier failed commit missed.
commit_store() {
  local error tries=0
  store_has_git || return 0
  until error=$(try_commit "$1" 2>&1); do
    tries=$((tries + 1))
    # Another session may be committing at this moment, or may just have committed these files ("On branch ...").
    case $error in *".lock': File exists"* | *'cannot lock ref'* | 'On branch '* | 'HEAD detached '*) [ $tries -lt 40 ] && sleep 0.1 && continue ;; esac
    warn "the store commit failed, and the next save will retry it: $(first_line "$error")"
    return 1
  done
}

# Pushes every commit the remote does not have, so it also sends what an earlier failed push missed.
push_store() {
  local remote error tries=0
  store_has_git || return 0
  remote=$(remote_name)
  [ -n "$remote" ] && store_git rev-parse -q --verify HEAD > /dev/null || return 0
  until error=$(store_git_remote push -q "$remote" HEAD); do
    tries=$((tries + 1))
    case $error in *'cannot lock ref'* | *'incorrect old value'*) [ $tries -lt 10 ] && sleep 0.2 && continue ;; esac
    warn "the push to the store's remote failed, and the next save will retry it: $(first_line "$error")"
    return 1
  done
}

# Copies the current version to .history, unless the store's git already has it.
keep_version() {
  local project=${THREAD%/*} folder
  [ -f "$THREAD" ] || return 0
  if store_has_git && ! store_git status --porcelain --untracked-files=all -- "$THREAD" 2>&1 | grep -q .; then return 0; fi
  folder=$STORE/.history/${project##*/}
  [ ! -L "$STORE/.history" ] && [ ! -L "$folder" ] || die "nothing saved. Refusing to follow a symlink: $folder"
  mkdir -p "$folder" || die "nothing saved. Cannot create $folder"
  claim "$folder" "$(basename "$THREAD" .md)-$(date -u +%Y%m%dT%H%M%SZ)"
  cat "$THREAD" 2>/dev/null > "$CLAIMED" && return
  rm -f "$CLAIMED"
  # Another session may have finished the thread at this moment. Its text is then in done, and nothing is lost.
  [ ! -e "$THREAD" ] || die "nothing saved. Cannot copy the current version to $folder"
}

cmd_save() {
  [ $# -eq 1 ] || usage
  local first='' second='' body next lines dir pdir
  load_store
  load_project
  find_thread "$1"
  ! is_finished || die "this thread is finished: $THREAD"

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
  # Later saves keep dir, unless that folder is gone. The work is then wherever this session runs.
  [ -d "$dir" ] || dir=$MAIN
  # A line break in a folder's name would add lines of its own to the front matter.
  case $dir in *[[:cntrl:]]*) dir='' ;; esac
  TMP_FILE=$(mktemp "$pdir/.tmp.XXXXXX") || die "cannot write in $pdir"
  {
    printf -- '---\nnext: %s\ndir: %s\n' "$next" "$dir" &&
      printf 'branch:%s\nhead:%s\n' "${BRANCH:+ $BRANCH}" "${HEAD_ID:+ $HEAD_ID}" &&
      printf 'saved: %s\n---\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" &&
      printf '%s' "$body"
  } > "$TMP_FILE" || die "cannot write in $pdir"
  keep_version
  mv -f "$TMP_FILE" "$THREAD" || die "cannot write $THREAD"
  TMP_FILE=
  echo "saved $THREAD"
  commit_store "save ${THREAD#"$STORE"/}" && push_store
  return 0
}

cmd_done() {
  [ $# -eq 1 ] || usage
  local outcome lines folder now end
  load_store
  load_project
  find_thread "$1"
  ! is_finished || die "already finished: $THREAD"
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
  TMP_FILE=$(mktemp "$folder/.tmp.XXXXXX") || die "cannot write in $folder"
  claim "$folder" "${now%%T*}-$(basename "$THREAD" .md)"
  # Move the thread away before reading it. If another session saves it from now on, that save is a new open thread.
  if ! mv -f "$THREAD" "$CLAIMED" 2>/dev/null; then
    rm -f "$CLAIMED"
    die "cannot finish $THREAD. Another session may have finished it already"
  fi
  end=$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { print NR; exit }' "$CLAIMED")
  {
    if [ -n "$end" ]; then head -n $((end - 1)) "$CLAIMED" | sed -e '/^closed:/d' -e '/^outcome:/d'; else echo ---; fi &&
      printf 'closed: %s\noutcome: %s\n' "$now" "$outcome" &&
      if [ -n "$end" ]; then tail -n +"$end" "$CLAIMED"; else echo --- && cat "$CLAIMED"; fi
  } > "$TMP_FILE" && mv -f "$TMP_FILE" "$CLAIMED" || die "moved the thread to $CLAIMED, but could not add the outcome"
  TMP_FILE=
  echo "finished $CLAIMED"
  commit_store "finish ${THREAD#"$STORE"/}" && push_store
  return 0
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
    head && (i = index($0, ":")) { v = substr($0, i + 1); sub(/^ /, "", v); gsub(/[[:cntrl:]]/, " ", v); f[substr($0, 1, i - 1)] = v }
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

# clip <text>: at most 200 bytes
clip() { if [ ${#1} -gt 200 ]; then printf '%s...' "$(shorten "$1" 197)"; else printf '%s' "$1"; fi; }

# For a session start hook. Its output goes into the session, so it stays short.
list_hook() {
  local file saved dir branch head next name
  cd "${CLAUDE_PROJECT_DIR:-.}" && load_store && load_project
  while IFS= read -r file; do set -- "$@" "$file"; done < <(open_files "$STORE/$PROJECT"; adopted_files)
  [ $# -gt 0 ] || return 0
  echo "$PROJECT has $(count $#) saved by the handoff skill. Tell the user. Start one only if they ask."
  while IFS=$SEP read -r saved file dir branch head next; do
    name=${file##*/}
    load_flags "$dir" "$branch" "$head" "$saved"
    echo "- ${name%.md} ($(age "$saved"))${FLAGS:+ [$FLAGS]}: $(clip "${next:-not recorded}")"
  done < <(read_threads "$@" | head -n 10)
  [ $# -le 10 ] || echo "$(($# - 10)) more"
}

cmd_list() {
  local file
  # A failing hook would show an error at the start of every session.
  if [ "$*" = --hook ]; then (shift; list_hook) 2>/dev/null; exit 0; fi
  load_store
  case $# in
    0) ;;
    1)
      case $1 in --all) list_all ;; *) usage ;; esac
      return
      ;;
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
  if is_finished; then
    echo 'flags: finished'
  else
    load_flags "$(field "$THREAD" dir)" "$(field "$THREAD" branch)" "$(field "$THREAD" head)" "$(field "$THREAD" saved)"
    echo "flags: ${FLAGS:-none}"
  fi
  echo
  cat "$THREAD"
}

# The real path that <path> has, or will have once it is created
resolve() {
  local path=$1 rest=
  while [ ! -d "$path" ]; do
    rest=/${path##*/}$rest
    path=${path%/*}
    path=${path:-/}
  done
  path=$(real "$path")
  printf '%s\n' "${path%/}$rest"
}

# Whether <dir> has nothing in it, apart from the file that Finder leaves behind
is_empty() { [ -z "$(find "$1" -mindepth 1 -maxdepth 1 ! -name .DS_Store 2>/dev/null | head -n 1)" ]; }

# Whether everything in <dir> could have been put there by this script
is_store() {
  local entry other
  for entry in "$1"/* "$1"/.*; do
    case ${entry##*/} in . | .. | .git | .git-off | .history | .gitignore | .gitattributes | .DS_Store) continue ;; esac
    [ -e "$entry" ] || continue
    [ -d "$entry" ] && [ ! -L "$entry" ] || return 1
    other=$(find "$entry" -mindepth 1 ! -name .DS_Store ! -name '.tmp.*' ! -path "$entry/done" ! -name '*.md')
    [ -z "$other" ] || return 1
    other=$(find "$entry" -type f -name '*.md' -exec grep -L '^saved: ' {} +)
    [ -z "$other" ] || return 1
  done
}

# Prints what could make git run commands in a repository that this script may not have made: each setting that git does
# not write by itself. The values can hold secrets, so it prints only the names.
risky_settings() {
  if [ ! -d "$1" ] || [ -L "$1" ] || [ -e "$1/commondir" ]; then echo "  settings in another folder"; return; fi
  { git config --file "$1/config" --name-only --list 2>/dev/null || echo "a config file that git cannot read"; } |
    grep -vE -e '^core\.(repositoryformatversion|filemode|bare|logallrefupdates|ignorecase|precomposeunicode|symlinks)$' \
      -e '^(user\.(name|email)|extensions\.(objectformat|refstorage))$' \
      -e '^(remote\..*\.(url|pushurl|fetch)|branch\..*\.(remote|merge))$' | tr '\001-\011\013-\037\177' '?' | sed 's/^/  /'
}

# Whether a URL has a password or a token in it. A user name alone is normal for ssh, but in https it can be a token.
has_credentials() {
  local user=${1#*://}
  user=${user%%/*}
  case $1 in *://*) ;; *) return 1 ;; esac
  case $user in *@*) user=${user%@*} ;; *) return 1 ;; esac
  case $(printf '%s' "${1%%://*}" | lower) in *ssh*) case $user in *:*) return 0 ;; *) return 1 ;; esac ;; esac
}

setup_status() {
  local dir url='' storage='plain folder, with dated copies in .history' n=0 project file
  dir=$(config_dir)
  if [ -z "$dir" ]; then
    echo "not set up"
    if git --version > /dev/null 2>&1; then echo "git: installed"; else echo "git: not installed"; fi
    return
  fi
  load_store
  if store_has_git; then
    storage='local git'
    [ -z "$(remote_name)" ] || url=$(store_git config "remote.$(remote_name).url")
    [ -z "$url" ] || storage="git, pushed to $(first_line "$url")"
  fi
  while IFS= read -r project; do
    while IFS= read -r file; do [ -z "$file" ] || n=$((n + 1)); done < <(open_files "$project")
  done < <(project_dirs)
  printf 'store: %s\nstorage: %s\n%s in the store\n' "$dir" "$storage" "$(count $n)"
}

cmd_setup() {
  [ $# -gt 0 ] || { setup_status; return; }
  local dir='' storage='' remote='' yes='' old='' target source asks='' outer repo risky
  while [ $# -gt 0 ]; do
    case $1 in
      --yes) yes=1; shift; continue ;;
      --dir | --storage | --remote) [ $# -ge 2 ] && [ -n "$2" ] || usage ;;
      *) usage ;;
    esac
    case $1 in --dir) dir=$2 ;; --storage) storage=$2 ;; *) remote=$2 ;; esac
    shift 2
  done

  old=$(config_dir)
  if [ -n "$old" ] && [ ! -d "$old" ]; then warn "the old store $old no longer exists"; old=; fi
  dir=${dir:-$old}
  [ -n "$dir" ] || die "give a folder for the store: --dir <path>"
  # shellcheck disable=SC2088
  case $dir in '~') dir=$HOME ;; '~/'*) dir=$HOME/${dir#'~/'} ;; esac
  case $dir/ in *"$NL"* | */../* | */./*) die "write the store's path without . or .. parts: $dir" ;; /*) ;; *) die "the store's path must be absolute: $dir" ;; esac
  while [ "$dir" != "${dir%/}" ]; do dir=${dir%/}; done
  target=$(resolve "${dir:-/}")
  case $(real "$HOME")/ in "$target"/*) die "the store needs a folder of its own, not $target" ;; esac

  source=$target
  [ -z "$old" ] || source=$(real "$old")
  if [ -z "$storage" ]; then
    [ -n "$old" ] || die "say how to store handoffs: --storage git or --storage plain"
    if [ -e "$source/.git" ]; then storage=git; else storage=plain; fi
  fi
  case $storage in git | plain) ;; *) usage ;; esac
  case $remote in
    '' | none) ;;
    -*) usage ;;
    *) [ "$storage" = git ] || die "a remote needs --storage git" ;;
  esac
  ! has_credentials "$remote" || die "the remote's URL holds a password or a token, which git would store in clear text. Use SSH or a credential helper instead"

  # Git trusts the settings in a repository that it is pointed at, and its owner could put commands there.
  [ ! -d "$target" ] || [ -O "$target" ] || die "nothing changed. $target belongs to another user"
  if [ "$source" != "$target" ]; then
    case $target/ in "$source"/*) die "the new store cannot be inside the old one: $source" ;; esac
    case $source/ in "$target"/*) die "the old store is inside that folder: $source" ;; esac
    if [ -e "$target" ] || [ -L "$target" ]; then
      [ -d "$target" ] && is_empty "$target" || die "nothing changed. $target already has files in it"
    fi
    asks="move the store from $source to $target$NL"
  elif [ -z "$old" ] && [ -d "$target" ]; then
    is_store "$target" || die "nothing changed. $target already has other files in it. Choose an empty or a new folder"
    for repo in "$target/.git" "$target/.git-off"; do
      [ -e "$repo" ] || [ -L "$repo" ] || continue
      risky=$(risky_settings "$repo")
      [ -z "$risky" ] || asks="${asks}use $repo, which has settings that can run commands at every save:$NL$risky$NL"
    done
  fi
  if [ "$storage" = plain ] && [ -e "$source/.git" ]; then
    [ ! -e "$source/.git-off" ] || die "nothing changed. $source has both .git and .git-off. Move one of them away first"
    asks="${asks}turn git off, and keep its history in .git-off$NL"
  fi
  if [ -n "$asks" ] && [ -z "$yes" ]; then
    printf 'nothing changed yet. With --yes, this will:\n%s' "$asks"
    exit 3
  fi

  if [ "$source" != "$target" ]; then
    mkdir -p "${target%/*}" || die "cannot create ${target%/*}"
    if [ -d "$target" ]; then rm -f "$target/.DS_Store"; rmdir "$target" || die "cannot replace $target"; fi
    mv "$source" "$target" || die "could not move the store. It is still in use at $source"
    # The old path may have been a symlink to the folder that just moved.
    [ ! -L "$old" ] || rm -f "$old"
  else
    mkdir -p "$target" || die "cannot create $target"
  fi
  mkdir -p "${CONFIG%/*}" && printf 'dir=%s\n' "$dir" > "$CONFIG" || die "cannot write $CONFIG"
  load_store

  if [ "$storage" = plain ]; then
    [ ! -e "$STORE/.git" ] || mv "$STORE/.git" "$STORE/.git-off" || die "cannot turn git off in $STORE"
  elif ! git --version > /dev/null 2>&1; then
    warn "git is not installed, so the store is a plain folder"
  else
    if [ -e "$STORE/.git" ]; then :
    elif [ -e "$STORE/.git-off" ]; then mv "$STORE/.git-off" "$STORE/.git" || die "cannot turn git on in $STORE"
    else git init -q --template= "$STORE" 2>/dev/null || die "git init failed in $STORE, so the store is a plain folder"; fi
    set_remote "$remote"
    commit_store "set up the store" && push_store
  fi
  outer=$(git -C "$STORE/.." rev-parse --show-toplevel 2>/dev/null)
  [ -z "$outer" ] || warn "the store is inside the repository $outer. Keep it out of that repository's commits"
  setup_status
}

# set_remote <url>, or none to stop pushing. Without a URL the remote stays as it is.
set_remote() {
  local error
  case $1 in
    '') return ;;
    none) while [ -n "$(remote_name)" ]; do store_git remote remove "$(remote_name)" || return; done; return ;;
  esac
  store_git remote add origin "$1" 2>/dev/null || store_git remote set-url origin "$1" || die "git rejected the remote"
  # A new store has nothing to push yet, so a wrong address would otherwise stay hidden until the first save.
  if ! store_git rev-parse -q --verify HEAD > /dev/null; then
    error=$(store_git_remote ls-remote origin) || warn "cannot reach the remote: $(first_line "$error")"
  fi
}

command=${1:-}
[ $# -eq 0 ] || shift
case $command in
  save) cmd_save "$@" ;;
  list) cmd_list "$@" ;;
  show) cmd_show "$@" ;;
  done) cmd_done "$@" ;;
  setup) cmd_setup "$@" ;;
  *) usage ;;
esac
