. "$(dirname "$0")/lib.sh"

unset CLAUDE_PROJECT_DIR
# silent: the hook printed nothing at all, and succeeded
silent() { h list --hook <<< '{"source":"startup"}'; eq "$CODE" 0; eq "$OUT" ""; eq "$ERR" ""; }

test_silent_without_setup_or_threads() {
  silent
  plain_store; silent
  save_ok t; ok done t <<< x; silent
}

test_silent_when_the_store_is_broken() {
  plain_store; save_ok t
  rm -r "$STORE"; silent
  echo nonsense > .config/handoff/config; silent
}

test_lists_threads_with_age_flags_and_next() {
  plain_store; repo shop; cd shop || exit 1
  git switch -q -c side; g commit -q --allow-empty -m x; save_ok t "Fix the rounding."
  git switch -q main; g merge -q side
  ok list --hook < /dev/null
  has "$OUT" "shop has 1 open thread"; has "$OUT" "- t (saved just now) [MERGED]: Fix the rounding."
}

test_uses_the_directory_the_session_started_in() {
  plain_store; mkdir a b; (cd a && save_ok from-a); (cd b && save_ok from-b)
  cd b || exit 1; export CLAUDE_PROJECT_DIR=$HOME/a
  ok list --hook; has "$OUT" from-a; hasnt "$OUT" from-b
}

test_ten_at_most_and_short() {
  plain_store
  long=$(printf '\303\251%.0s' $(seq 1 3000)); name=$(printf 'n%.0s' $(seq 1 90))
  for n in 0 1 2 3 4 5 6 7 8 9; do save_ok "$name-$n" "$long"; done
  ok list --hook; eq "$(printf '%s\n' "$OUT" | grep -c '^- ')" 10; hasnt "$OUT" " more"
  save_ok "$name-10" "$long"; save_ok "$name-11" "$long"
  ok list --hook; eq "$(printf '%s\n' "$OUT" | grep -c '^- ')" 10; eq "$(printf '%s\n' "$OUT" | tail -1)" "2 more"
  [ ${#OUT} -lt 10000 ] || fail "${#OUT} characters"
  # Without the two-byte characters, any byte that is left over is half of one.
  left=$(printf '%s' "$OUT" | LC_ALL=C sed $'s/\303\251//g' | LC_ALL=C tr -d '\000-\177')
  eq "$left" "" "broken UTF-8"
}

test_control_characters_are_not_printed() {
  plain_store; save_ok t "a$(printf '\033')[31mred$(printf '\037')b"
  ok list; hasnt "$OUT" "$(printf '\033')"; ok list --hook; hasnt "$OUT" "$(printf '\033')"; has "$OUT" "red b"
}

test_the_plugin_hook_runs_the_script() {
  plain_store; save_ok t
  hooks=$ROOT/plugins/handoff/hooks/hooks.json
  eq "$(sed -n 's/.*"matcher": "\(.*\)".*/\1/p' "$hooks")" "startup|clear"
  command=$(sed -n 's/.*"command": "\(.*\)",$/\1/p' "$hooks" | sed 's/\\"/"/g')
  export CLAUDE_PLUGIN_ROOT=$ROOT/plugins/handoff
  has "$(sh -c "$command" < /dev/null)" "- t (saved just now)"
}

run_tests
