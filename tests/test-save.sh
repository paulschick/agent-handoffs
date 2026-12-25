. "$(dirname "$0")/lib.sh"

shop() { plain_store; repo "$HOME/code/shop" https://example.com/acme/shop.git; cd "$HOME/code/shop" || exit 1; }

test_no_config_says_to_run_setup() {
  repo r https://example.com/acme/shop.git; cd r || exit 1
  for c in "list" "list --all" "show x" "save x" "done x"; do
    bad $c <<< "next: a$NL${NL}b"
    has "$ERR" "setup"
  done
  [ ! -e "$HOME/.config" ] || fail "wrote something without a config"
}

test_save_list_show() {
  shop
  save_ok checkout-form "Fix the coupon rounding." "# Checkout form"
  eq "$OUT" "saved $STORE/example.com__acme__shop/checkout-form.md"
  ok list
  has "$OUT" "example.com__acme__shop: 1 open thread"
  has "$OUT" "next: Fix the coupon rounding."
  has "$OUT" "file: $STORE/example.com__acme__shop/checkout-form.md"
  has "$OUT" "saved just now"
  for t in checkout-form "$STORE/example.com__acme__shop/checkout-form.md"; do
    ok show "$t"
    has "$OUT" "# Checkout form"
    has "$OUT" "dir: $HOME/code/shop"
    has "$OUT" "branch: main"
    has "$OUT" "head: $(git rev-parse --short HEAD)"
  done
}

test_list_empty_and_newest_first() {
  shop
  ok list
  eq "$OUT" "example.com__acme__shop: no open threads"
  save_ok older; save_ok newer
  sed 's/^saved: .*/saved: 2001-02-03T04:05:06Z/' "$STORE/example.com__acme__shop/older.md" > x && mv x "$STORE/example.com__acme__shop/older.md"
  ok list
  has "${OUT%%older (*}" "newer (" "newest first"
  has "$OUT" "d ago"
}

test_urls_give_one_name() {
  plain_store
  repo r; cd r || exit 1
  git remote add origin x
  for url in https://example.com/Acme/Shop.git https://example.com/acme/shop git@example.com:acme/shop.git \
    ssh://git@example.com:22/acme/shop.git ssh://git@example.com/acme/shop/ https://u@EXAMPLE.com:8443/acme/shop.git; do
    git remote set-url origin "$url"
    ok list
    eq "$OUT" "example.com__acme__shop: no open threads" "$url"
  done
}

test_body_is_saved_byte_for_byte() {
  shop
  # shellcheck disable=SC2016
  printf '%s' '# Body `date` $HOME $(id) \n '"'single' \"double\"$NL$NL---${NL}next: not a field$NL	tab \\ end$NL$NL" > "$TMP/body"
  printf 'caf\303\251 no newline at end' >> "$TMP/body"
  { printf 'next: Use `x` and $y "now"\n\n'; cat "$TMP/body"; } > "$TMP/in"
  ok save t < "$TMP/in"
  sed '1,/^saved: /d' "$STORE/example.com__acme__shop/t.md" | sed 1d > "$TMP/got"
  cmp "$TMP/body" "$TMP/got" || fail "body changed"
  has "$(cat "$STORE/example.com__acme__shop/t.md")" 'next: Use `x` and $y "now"'
  { printf 'next: a\n\nbody\n\n\n'; } > "$TMP/in"
  ok save t < "$TMP/in"
  eq "$(tail -c 7 "$STORE/example.com__acme__shop/t.md" | od -An -tx1 | tr -d ' \n')" 626f64790a0a0a "trailing newlines"
}

test_save_again_replaces() {
  shop
  save_ok t one "# One"
  # A second link to the old file shows whether the save replaced the file or wrote into it.
  ln "$STORE/example.com__acme__shop/t.md" "$TMP/old"
  save_ok t two "# Two"
  has "$(cat "$TMP/old")" "# One" "old file was written into"
  hasnt "$(cat "$STORE/example.com__acme__shop/t.md")" "# One"
  save_ok "$STORE/example.com__acme__shop/t.md" three "# Three"
  has "$(cat "$STORE/example.com__acme__shop/t.md")" "# Three"
  eq "$(tree "$STORE/example.com__acme__shop")" "./t.md" "no temporary files left"
}

test_rejects_bad_names_and_paths() {
  shop
  save_ok good
  echo x > "$HOME/outside.md"
  mkdir -p "$STORE/.git"; echo x > "$STORE/.git/x.md"
  ln -s "$HOME/outside.md" "$STORE/example.com__acme__shop/link.md"
  before=$(tree "$HOME")
  for t in "" ../evil Upper under_score "a b" -x a.md 'a$b' "$HOME/outside.md" "$STORE/../outside.md" \
    "$STORE/x.md" "$STORE/.git/x.md" "$STORE/example.com__acme__shop/none.md" "$STORE/example.com__acme__shop/link.md" link /etc/hosts; do
    bad save "$t" <<< "next: a$NL${NL}b"
    bad show "$t" < /dev/null
    [ -n "$ERR" ] || fail "no message for [$t]"
  done
  bad show none; has "$ERR" none
  eq "$(tree "$HOME")" "$before" "files changed"
  eq "$(cat "$HOME/outside.md")" x
}

test_rejects_incomplete_input() {
  shop
  for input in "" "next: a" "next: a$NL" "next: a$NL$NL" "next: a$NL$NL  $NL	$NL" "next:$NL${NL}body" "next:   $NL${NL}body" \
    "body only" "$NL${NL}body" "next: a${NL}body"; do
    bad save t <<< "$input"
    has "$ERR" "nothing saved"
  done
  eq "$(tree "$STORE")" ""
}

test_rejects_secrets_without_printing_them() {
  shop
  local tail20=abcdefghij0123456789 AWS=ABCDEFGH12345678
  for s in "-----BEGIN RSA PRIVATE"" KEY-----" "-----BEGIN PRIVATE"" KEY-----" "AK""IA$AWS" "AS""IA$AWS" "gh""p_$tail20" \
    "gh""s_$tail20" "github""_pat_$tail20" "xo""xb-$tail20" "sk-""ant-api03-$tail20" "sk-""proj-$tail20" "sk-""$tail20"; do
    bad save t <<< "next: a$NL${NL}fine${NL}key=$s end"
    has "$ERR" "line: 4"
    hasnt "$ERR$OUT" "$s"
    bad save t <<< "next: use $s$NL${NL}fine"
    has "$ERR" "line: 1"
  done
  eq "$(tree "$STORE")" ""
  save_ok t "ok" "task-some-long-hyphenated-branch-name, risk-ant-colony-0123456789, sk-learn, AKIA, ghp_short"
}

test_escapes_do_not_hide_a_secret() {
  shop
  for s in '\n' '\t' '%3D' '%3d' '\u003d' '\x3D' '\033[0m' "$(printf '\033')[1;31m"; do
    bad save t <<< "next: a$NL${NL}log: \"x${s}gh""p_abcdefghij0123456789\""; has "$ERR" "line: 3"
  done
}

test_carriage_returns_do_not_hide_a_secret() {
  shop; save_ok t; before=$(cat "$STORE/example.com__acme__shop/t.md")
  bad save t <<< "next: use sk-""ant-$(printf '\r')api03-abcdefghij0123456789$NL${NL}b"; has "$ERR" "line: 1"
  bad save t <<< "next: a$NL${NL}100%$(printf '\r')AK""IAABCDEFGHIJKLMNOP"; has "$ERR" "line: 3"
  bad save t <<< "next: a$NL${NL}word$(printf '\r')AK""IAABCDEFGHIJKLMNOP"; has "$ERR" "line: 3"
  bad done t <<< "used sk-""ant-$(printf '\r')api03-abcdefghij0123456789"; has "$ERR" "line: 1"
  eq "$(cat "$STORE/example.com__acme__shop/t.md")" "$before"
}

run_tests
