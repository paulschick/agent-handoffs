. "$(dirname "$0")/lib.sh"

commit() { g -C "$HOME/shop" commit -q --allow-empty -m "${1:-more}"; }
shop() { plain_store; repo shop; cd shop || exit 1; }
side() { git switch -q -c side; commit "side work"; }
# flags_are <thread> <flags or none>: the same answer from show and list
flags_are() {
  ok show "$1"; eq "$ERR" ""
  eq "$(printf '%s\n' "$OUT" | sed -n 's/^flags: //p')" "$2" "show flags"
  ok list; eq "$ERR" ""
  line=$(printf '%s\n' "$OUT" | grep "^$1 (")
  if [ "$2" = none ]; then hasnt "$line" "["; else has "$line" " [$2]"; fi
}
saved_days_ago() {
  local s=$(($(date -u +%s) - $2 * 86400 - ${3:-0})) f
  s=$(date -u -r $s +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$s" +%Y-%m-%dT%H:%M:%SZ)
  for f in "$STORE"/*/"$1.md"; do sed "s/^saved: .*/saved: $s/" "$f" > "$TMP/x" && mv "$TMP/x" "$f"; done
}

test_fresh_thread_has_no_flags() {
  shop; save_ok on-default; flags_are on-default none
  side; save_ok on-side; flags_are on-side none
}

test_branch_gone() {
  shop; side; save_ok t; git switch -q main; git branch -q -D side
  flags_are t "BRANCH GONE"
}

test_merged() {
  shop; side; save_ok t; git switch -q main; g merge -q --no-ff -m merge side
  flags_are t MERGED
  git branch -q -D side
  flags_are t "BRANCH GONE, MERGED"
}

test_default_branch_never_shows_merged() {
  shop; save_ok t; flags_are t none; commit; flags_are t "+1 COMMITS"
}

test_commits_after_the_save() {
  shop; side; save_ok t; commit; commit; flags_are t "+2 COMMITS"
}

test_commit_missing() {
  shop; side; save_ok t
  git reset -q --hard main; git reflog expire --expire=now --all; git gc -q --prune=now
  flags_are t "COMMIT MISSING"
}

test_folder_missing() {
  shop; save_ok t; cd "$HOME" || exit 1; f=$STORE/shop/t.md; mv shop gone
  ok show "$f"; has "$OUT" "${NL}flags: FOLDER MISSING$NL"; eq "$ERR" ""
  ok list --all; has "$OUT" "[FOLDER MISSING]"
}

test_old_after_14_days() {
  shop; save_ok t
  saved_days_ago t 14 -60; flags_are t none
  saved_days_ago t 14 60; flags_are t OLD
  ok list; has "$OUT" "saved 14d ago"
}

test_dates_across_leap_days_and_years() {
  shop; save_ok t
  for d in 60 366 800 1500; do saved_days_ago t $d 30; ok list; has "$OUT" "saved ${d}d ago"; done
}

test_no_git_shows_only_old_and_folder_missing() {
  plain_store; mkdir notes; cd notes || exit 1
  save_ok t; flags_are t none; saved_days_ago t 20; flags_are t OLD
}

test_default_branch_from_origin_head() {
  plain_store; repo up; git -C up branch -m trunk; git clone -q --bare up up.git; git clone -q up.git shop; cd shop || exit 1
  save_ok t; flags_are t none
  side; save_ok s; flags_are s none
  g push -q origin side:trunk; git fetch -q; flags_are s MERGED
}

test_default_branch_master_or_none() {
  shop; git branch -m master; side; save_ok t; git switch -q master; g merge -q side; flags_are t MERGED
  git branch -m other; flags_are t none
}

test_detached_head() {
  shop; commit; git switch -q --detach; save_ok t; flags_are t none
}

test_flags_never_change_or_close_a_thread() {
  shop; side; save_ok t; git switch -q main; g merge -q side; git branch -q -D side; saved_days_ago t 90
  before=$(cat "$STORE/shop/t.md"); flags_are t "BRANCH GONE, MERGED, OLD"
  eq "$(cat "$STORE/shop/t.md")" "$before"; eq "$(tree "$STORE")" "./shop/t.md"
}

test_flags_do_not_use_the_network() {
  printf '#!/bin/sh\ntouch "%s/touched"\n' "$TMP" > "$TMP/remote"; chmod +x "$TMP/remote"
  shop; git remote add origin "ext::$TMP/remote"; git config protocol.ext.allow always
  git config remote.origin.promisor true; git config remote.origin.partialclonefilter blob:none
  side; save_ok t
  f=$(printf '%s' "$OUT" | sed 's/^saved //'); sed 's/^head: .*/head: 1234567890abcdef1234567890abcdef12345678/' "$f" > "$TMP/x"; mv "$TMP/x" "$f"
  ok show t; has "$OUT" "COMMIT MISSING"
  [ ! -e "$TMP/touched" ] || fail "contacted the remote"
}

run_tests
