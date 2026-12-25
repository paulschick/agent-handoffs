. "$(dirname "$0")/lib.sh"

work() { mkdir "$HOME/work"; cd "$HOME/work" || exit 1; }
history() { (cd "$STORE" && find .history -type f 2>/dev/null | sort); }

test_git_store_commits_save_and_done() {
  git_store; work
  save_ok t one "# One"; eq "$ERR" ""; eq "$(commits)" 1; clean
  save_ok t two "# Two"; eq "$(commits)" 2; clean
  has "$(git -C "$STORE" show HEAD~1:work/t.md)" "# One"
  ok done t <<< Finished.; eq "$ERR" ""; eq "$(commits)" 3; clean
  eq "$(git -C "$STORE" ls-files)" "work/done/$(date -u +%Y-%m-%d)-t.md"
  eq "$(history)" "" "no .history with git"
}

test_plain_store_keeps_dated_copies() {
  plain_store; work
  save_ok t one "# One"; eq "$(history)" ""
  save_ok t two "# Two"; save_ok t three "# Three"; save_ok t four "# Four"
  eq "$(history | wc -l | tr -d ' ')" 3
  has "$(cat "$STORE"/.history/work/t-*.md)" "# One"; has "$(cat "$STORE"/.history/work/t-*.md)" "# Three"
  history | grep -qE '^\.history/work/t-[0-9]{8}T[0-9]{6}Z(-[0-9]+)?\.md$' || fail "name: $(history)"
  ok list; has "$OUT" "1 open thread"; ok list --all; hasnt "$OUT" history
}

test_store_inside_another_repository() {
  repo outer; plain_store; rm -r "$STORE"; STORE=$HOME/outer/store; mkdir "$STORE"; echo "dir=$STORE" > .config/handoff/config
  work; save_ok t one; save_ok t two; ok done t <<< x
  eq "$ERR" ""; eq "$(git -C "$HOME/outer" rev-list --count HEAD)" 1 "outer commits"
  eq "$(git -C "$HOME/outer" diff --cached --name-only)" "" "outer index"
  [ -n "$(history)" ] || fail "no dated copy"
  mkdir "$STORE/.git"; save_ok t three; has "$ERR" warning
  eq "$(git -C "$HOME/outer" rev-list --count HEAD)" 1 "outer commits with a broken .git"
}

test_run_from_a_git_hook() {
  git_store; repo shop; cd shop || exit 1
  export GIT_DIR=$HOME/shop/.git GIT_INDEX_FILE=$HOME/shop/.git/index GIT_WORK_TREE=$HOME/shop
  save_ok t; unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
  eq "$(commits)" 1; eq "$(git rev-list --count HEAD)" 1
}

test_failed_commit_warns_once_and_is_caught_up() {
  git_store; work; save_ok a
  block_commits
  save_ok b one "# Missed"; eq "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" 1 "warning lines"; has "$ERR" "COMMIT_EDITMSG"
  [ -f "$STORE/work/b.md" ] || fail "not saved"
  save_ok b two "# Second"
  has "$(cat "$STORE"/.history/work/b-*.md)" "# Missed" "uncommitted version kept"
  rmdir "$STORE/.git/COMMIT_EDITMSG"
  save_ok c; eq "$ERR" ""; clean; has "$(git -C "$STORE" ls-files)" "work/b.md"
}

test_no_identity_and_signing_on() {
  git_store; work
  git config --global commit.gpgSign true; git config --global user.signingKey none; git config --global user.useConfigOnly true
  save_ok t; eq "$ERR" ""; eq "$(git -C "$STORE" log -1 --format=%ae)" handoff@localhost
  git config --global user.name Sam; git config --global user.email sam@example.com
  save_ok t changed; eq "$ERR" ""; eq "$(git -C "$STORE" log -1 --format='%an %ae')" "Sam sam@example.com"
}

test_global_ignore_does_not_hide_threads() {
  git_store; work; echo '*.md' > "$HOME/.ignore"; git config --global core.excludesFile "$HOME/.ignore"
  save_ok t; eq "$(git -C "$STORE" ls-files)" work/t.md
}

saves_at_once() {
  local n
  work
  for n in 1 2 3 4 5 6; do
    "$BASH" "$HANDOFF" save same <<< "next: $n$NL$NL$(printf "line $n %.0s" $(seq 1 3000))" 2>> "$TMP/errors" &
    "$BASH" "$HANDOFF" save "own-$n" <<< "next: $n$NL${NL}Own $n" 2>> "$TMP/errors" &
  done > /dev/null
  wait
  eq "$(cat "$TMP/errors")" ""
  n=$(sed -n 's/^next: //p' "$STORE/work/same.md")
  eq "$(sed 1,7d "$STORE/work/same.md")" "$(printf "line $n %.0s" $(seq 1 3000))" "file is whole"
  for n in 1 2 3 4 5 6; do has "$(cat "$STORE/work/own-$n.md")" "Own $n"; done
  eq "$(find "$STORE" -name '.tmp*')" ""
}
test_saves_at_the_same_time_plain() { plain_store; saves_at_once; }
test_saves_at_the_same_time_git() { git_store; saves_at_once; clean; }

test_programs_named_in_the_store_do_not_run() {
  git_store; work; printf '#!/bin/sh\ntouch "%s/ran"\n' "$TMP" > "$TMP/program"; chmod +x "$TMP/program"
  mkdir -p "$STORE/.git/hooks"; cp "$TMP/program" "$STORE/.git/hooks/pre-commit"; git -C "$STORE" config core.fsmonitor "$TMP/program"
  save_ok t; eq "$ERR" ""; [ ! -e "$TMP/ran" ] || fail "a program ran"; eq "$(git -C "$STORE" rev-list --count HEAD)" 1
}

test_a_history_link_out_of_the_store_is_refused() {
  plain_store; work; save_ok t one; mkdir "$HOME/out"; ln -s "$HOME/out" "$STORE/.history"
  bad save t <<< "next: two$NL${NL}b"; has "$ERR" symlink; eq "$(ls "$HOME/out")" ""
  has "$(cat "$STORE/work/t.md")" "next: one"; eq "$(find "$STORE" -name '.tmp*')" ""
}

test_a_project_link_out_of_the_store_is_refused() {
  plain_store; work; save_ok t; mv "$STORE/work" "$HOME/out"; ln -s "$HOME/out" "$STORE/work"
  for c in save show done; do bad $c t <<< "next: two$NL${NL}b"; has "$ERR" symlink; done
  eq "$(ls "$HOME/out")" t.md
}

test_the_users_own_hooks_do_not_run() {
  mkdir hooks template template/hooks; printf '#!/bin/sh\ntouch "%s/ran"\nexit 1\n' "$TMP" > hooks/pre-commit; chmod +x hooks/pre-commit
  cp hooks/pre-commit template/hooks/
  git config --global core.hooksPath "$HOME/hooks"; git config --global init.templateDir "$HOME/template"
  STORE=$HOME/store; ok setup --dir "$STORE" --storage git; save_ok t; eq "$ERR" ""; eq "$(commits)" 1
  git config --global --unset core.hooksPath; save_ok t two; eq "$ERR" ""; eq "$(commits)" 2
  [ ! -e "$TMP/ran" ] || fail "a hook ran"
}

test_uncommitted_version_is_kept_with_untracked_files_hidden() {
  git config --global status.showUntrackedFiles no
  git_store; work; block_commits
  save_ok t one "# One"; has "$ERR" "failed"; hasnt "$ERR:" "it: :"
  save_ok t two "# Two"; has "$(cat "$STORE"/.history/work/t-*)" "# One"
}

run_tests
