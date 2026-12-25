. "$(dirname "$0")/lib.sh"

shop() { plain_store; repo shop https://example.com/acme/shop.git; cd shop || exit 1; }
finish() { ok done "$1" <<< "${2:-It works.}"; FILE=${OUT#finished }; }

test_done_moves_the_thread() {
  shop; save_ok t "Next." "# Body"
  today=$(date -u +%Y-%m-%d)
  finish t "Shipped."
  eq "$FILE" "$STORE/acme__shop/done/$today-t.md"
  eq "$(tree "$STORE")" "./acme__shop/done/$today-t.md"
  text=$(cat "$FILE")
  has "$text" "${NL}closed: ${today}T"; has "$text" "${NL}outcome: Shipped.$NL---$NL# Body"; has "$text" "next: Next."
  ok list; eq "$OUT" "acme__shop: no open threads"
  ok list --all; eq "$OUT" "no open threads in any project"
  bad show t; bad done t <<< again
  ok show "$FILE"; has "$OUT" "outcome: Shipped."
  bad done "$FILE" <<< again; has "$ERR" "already finished"
  bad save "$FILE" <<< "next: a$NL${NL}b"; has "$ERR" "finished"
}

test_outcome_survives_and_body_is_unchanged() {
  shop
  { printf 'next: n\n\n# B `x` $y\n---\nclosed: not a field\n\nno newline'; } | (ok save t)
  sed '1,/^saved: /d' "$STORE/acme__shop/t.md" > "$TMP/want"
  # shellcheck disable=SC2016
  finish t 'Used `x`, $HOME, \n, "a" and '"'b' & / |"
  # shellcheck disable=SC2016
  has "$(cat "$FILE")" 'outcome: Used `x`, $HOME, \n, "a" and '"'b' & / |$NL"
  sed '1,/^outcome: /d' "$FILE" > "$TMP/got"
  cmp "$TMP/want" "$TMP/got" || fail "body changed"
}

test_taken_names_are_kept() {
  shop
  for n in 1 2 3; do save_ok t "$n" "# Body $n"; finish t "Outcome $n"; done
  today=$(date -u +%Y-%m-%d)
  has "$(cat "$STORE/acme__shop/done/$today-t.md")" "Outcome 1"
  has "$(cat "$STORE/acme__shop/done/$today-t-2.md")" "Outcome 2"
  has "$(cat "$STORE/acme__shop/done/$today-t-3.md")" "Outcome 3"
}

test_done_rejects_a_missing_outcome_and_secrets() {
  shop; save_ok t
  bad done t < /dev/null; bad done t <<< "   "
  bad done t <<< "key gh""p_abcdefghij0123456789"; has "$ERR" "line: 1"; hasnt "$ERR" "abcdefghij"
  bad done none <<< x; bad done ../t <<< x
  eq "$(tree "$STORE")" "./acme__shop/t.md"
}

test_outcome_of_several_lines_becomes_one() {
  shop; save_ok t; finish t "one${NL}two"
  has "$(cat "$FILE")" "outcome: one two$NL"
}

test_thread_without_front_matter() {
  shop; mkdir "$STORE/acme__shop"; echo "# By hand" > "$STORE/acme__shop/t.md"
  ok list; has "$OUT" "t (save time unknown)"
  finish t; eq "$(sed 1,4d "$FILE")" "# By hand"
}

test_list_all_groups_by_project() {
  shop; save_ok one "Shop next"; save_ok two
  mkdir -p "$HOME/.notes"; cd "$HOME/.notes" || exit 1; save_ok three "Notes next"
  cd / || exit 1
  ok list --all
  has "$OUT" "acme__shop: 2 open threads"; has "$OUT" ".notes: 1 open thread"
  has "$OUT" "file: $STORE/acme__shop/one.md"; has "$OUT" "file: $STORE/.notes/three.md"; has "$OUT" "next: Notes next"
  bad list --nope
}

run_tests
