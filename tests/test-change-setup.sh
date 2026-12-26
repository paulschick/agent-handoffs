. "$(dirname "$0")/lib.sh"

# A store with an open thread, a finished one and an earlier version of the open one
used_store() {
  STORE=$HOME/one
  ok setup --dir "$STORE" --storage "$1"
  mkdir -p work; cd work || exit 1
  save_ok closed; ok done closed <<< x; save_ok t v1 "# Version one"; save_ok t v2 "# Version two"
  FILES=$(tree "$STORE"); DONE=work/done/$(date -u +%Y-%m-%d)-closed.md
}
bare() { git init -q --bare "$HOME/remote.git"; REMOTE=$HOME/remote.git; }
pushed() { eq "$(git -C "$REMOTE" rev-parse HEAD)" "$(git -C "$STORE" rev-parse HEAD)" "remote is up to date"; }
warned_once() { eq "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" 1 "warning lines"; has "$ERR" "$1"; }

test_push_every_save_and_catch_up() {
  bare; used_store git
  ok setup --remote "$REMOTE"; eq "$ERR" ""; has "$OUT" "pushed to $REMOTE"; pushed; eq "$(tree "$STORE")" "$FILES"
  save_ok t v3; eq "$ERR" ""; pushed
  mv "$REMOTE" "$REMOTE.away"; save_ok t v4; warned_once "push"; has "$(cat "$STORE/work/t.md")" "next: v4"
  mv "$REMOTE.away" "$REMOTE"; save_ok t v5; eq "$ERR" ""; pushed
  ok done t <<< x; pushed
}

test_failed_commit_and_push_warn_once() {
  bare; used_store git; ok setup --remote "$REMOTE"; rm -rf "$REMOTE"
  block_commits
  save_ok t v3; warned_once "commit"
}

test_never_pulls_or_merges() {
  bare; used_store git; ok setup --remote "$REMOTE"
  git clone -q "$REMOTE" other; g -C other commit -q --allow-empty -m elsewhere; git -C other push -q
  theirs=$(git -C "$REMOTE" rev-parse HEAD)
  save_ok t v3; warned_once "push"
  eq "$(git -C "$REMOTE" rev-parse HEAD)" "$theirs" "remote not overwritten"
  hasnt "$(git -C "$STORE" log --format=%s)" elsewhere
}

test_remote_that_cannot_be_reached() {
  ok setup --dir "$HOME/one" --storage git --remote "$HOME/none.git"; has "$ERR" "cannot reach the remote"; has "$OUT" "store: "
}

test_stop_pushing() {
  bare; used_store git; ok setup --remote "$REMOTE"; ok setup --storage git; has "$OUT" "pushed to"
  ok setup --remote none; has "$OUT" "local git"; pushed; eq "$(tree "$STORE")" "$FILES"; before=$(git -C "$REMOTE" rev-parse HEAD)
  save_ok t v3; eq "$(git -C "$REMOTE" rev-parse HEAD)" "$before"
}

test_move_asks_first_and_moves_everything() {
  for kind in git plain; do
    used_store $kind
    h setup --dir "$HOME/new/two"; eq $CODE 3; has "$OUT" "move the store"; [ ! -e "$HOME/new" ] || fail "moved without --yes"
    eq "$(tree "$STORE")" "$FILES"
    ok setup --dir "$HOME/new/two" --yes; eq "$ERR" ""
    [ ! -e "$HOME/one" ] || fail "old store left behind"
    STORE=$HOME/new/two; eq "$(tree "$STORE")" "$FILES"
    ok list; has "$OUT" "$STORE/work/t.md"
    if [ $kind = git ]; then eq "$(commits)" 4; else has "$(cat "$STORE"/.history/work/t-*)" "# Version one"; fi
    save_ok t v3; eq "$ERR" ""
    cd "$HOME" || exit 1; rm -rf new work .config
  done
}

test_move_to_a_used_folder_is_refused() {
  used_store git; mkdir "$HOME/full" "$HOME/empty"; echo x > "$HOME/full/x"; echo x > "$HOME/file"
  for to in "$HOME/full" "$HOME/file" "$STORE/inside"; do bad setup --dir "$to" --yes; eq $CODE 1 "$to"; done
  eq "$(cat "$HOME/.config/handoff/config")" "dir=$STORE"; eq "$(tree "$STORE")" "$FILES"
  ok setup --dir "$HOME/empty" --yes; eq "$(tree "$HOME/empty")" "$FILES"
}

test_move_a_store_behind_a_symlink() {
  mkdir "$HOME/dot"; ln -s "$HOME/dot" "$HOME/one"; used_store git
  ok setup --dir "$HOME/two" --yes; eq "$(tree "$HOME/two")" "$FILES"; [ ! -L "$HOME/one" ] || fail "dangling link"
}

test_git_off_and_on_again() {
  used_store git; bare; ok setup --remote "$REMOTE"
  h setup --storage plain; eq $CODE 3; has "$OUT" "turn git off"; [ -d "$STORE/.git" ] || fail "changed without --yes"
  ok setup --storage plain --yes; [ -d "$STORE/.git-off" ] && [ ! -e "$STORE/.git" ] || fail "not renamed"
  eq "$(tree "$STORE")" "$FILES"
  save_ok t v3; save_ok new; has "$(cat "$STORE"/.history/work/t-*)" "# Version two"
  ok setup --storage git; [ ! -e "$STORE/.git-off" ] || fail "not renamed back"
  eq "$ERR" ""; eq "$(commits)" 5; clean; pushed
  has "$(git -C "$STORE" ls-files)" work/new.md; [ -f "$STORE/$DONE" ] || fail "finished thread lost"
  has "$(git -C "$STORE" log -p --format=)" "# Version one"
}

test_plain_to_git() {
  used_store plain; ok setup --storage git; eq "$ERR" ""; eq "$(commits)" 1; clean; eq "$(tree "$STORE")" "$FILES"
}

test_move_and_git_off_together() {
  used_store git; h setup --dir "$HOME/two" --storage plain; has "$OUT" "move the store"; has "$OUT" "turn git off"
  ok setup --dir "$HOME/two" --storage plain --yes; [ -d "$HOME/two/.git-off" ] || fail "git still on"
  eq "$(tree "$HOME/two")" "$FILES"
}

test_old_store_is_gone() {
  used_store git; rm -rf "$STORE"; bad list; has "$ERR" "does not exist"
  ok setup --dir "$HOME/two" --storage git; has "$ERR" "no longer exists"; ok list
}

test_a_token_in_the_remote_is_refused() {
  used_store git; bad setup --remote "https://gh""p_abcdefghij0123456789@example.com/a/b.git"
  hasnt "$ERR" abcdefghij; hasnt "$(cat "$STORE/.git/config")" abcdefghij
}

test_a_password_in_an_existing_remote_is_not_printed() {
  used_store git; git -C "$STORE" remote add origin "https://sam:hunt@er2@127.0.0.1:1/x.git"
  ok setup; has "$OUT" "pushed to https://127.0.0.1:1/x.git"
  save_ok t v3; has "$ERR" "push"; hasnt "$ERR" er2
}

test_ssh_remotes_with_a_user_are_accepted() {
  used_store git; export GIT_SSH_COMMAND=false
  for url in git@example.com:a/b.git ssh://git@example.com:22/a/b.git "ssh://git@[::1]/a/b.git" SSH://git@example.com/a git+ssh://git@example.com/a https://example.com/@a/b.git; do
    git -C "$STORE" remote remove origin 2>/dev/null
    git config --global url."$HOME/nowhere/".insteadOf https://example.com/
    ok setup --remote "$url"; eq "$(git -C "$STORE" config remote.origin.url)" "$url"
  done
}

test_a_remote_that_never_answers() {
  used_store git; printf '#!/bin/sh\nsleep 60\n' > "$TMP/ssh"; chmod +x "$TMP/ssh"
  git -C "$STORE" remote add origin git@example.com:sam/x.git
  export GIT_SSH_COMMAND=$TMP/ssh HANDOFF_PUSH_SECONDS=2; SECONDS=0
  save_ok t v3; warned_once "no answer"; [ $SECONDS -lt 12 ] || fail "took $SECONDS seconds"
}

test_an_interrupted_push_stops_at_once() {
  used_store git; printf '#!/bin/sh\ntouch "%s/started"\nsleep 20\n' "$TMP" > "$TMP/ssh"; chmod +x "$TMP/ssh"
  git -C "$STORE" remote add origin git@example.com:sam/x.git; export GIT_SSH_COMMAND=$TMP/ssh GIT_SSH_VARIANT=ssh
  set -m; "$BASH" "$HANDOFF" save t <<< "next: a$NL${NL}b" > /dev/null 2>&1 & pid=$!; set +m
  for _ in $(seq 1 100); do [ -e "$TMP/started" ] && break; sleep 0.1; done
  [ -e "$TMP/started" ] || fail "the push never started"
  SECONDS=0; kill -TERM -- "-$pid"; wait "$pid" 2> /dev/null; [ $SECONDS -lt 8 ] || fail "took $SECONDS seconds"
}

test_a_failing_remote_is_tried_once() {
  used_store git; git -C "$STORE" remote add origin "$HOME/blockers.git"
  mkdir "$TMP/bin"; printf '#!/bin/sh\necho "$*" >> "%s/calls"\nexec "%s" "$@"\n' "$TMP" "$(command -v git)" > "$TMP/bin/git"; chmod +x "$TMP/bin/git"
  PATH=$TMP/bin:$PATH; save_ok t v3; warned_once blockers; eq "$(grep -c ' push ' "$TMP/calls")" 1
}

test_plain_storage_with_no_remote() {
  used_store git; ok setup --storage plain --remote none --yes; has "$OUT" "plain folder"; eq "$(tree "$STORE")" "$FILES"
}

run_tests
