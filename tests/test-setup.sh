. "$(dirname "$0")/lib.sh"

S=.agents/handoffs
no_git() { mkdir -p "$TMP/bin"; printf '#!/bin/sh\nexit 127\n' > "$TMP/bin/git"; chmod +x "$TMP/bin/git"; PATH=$TMP/bin:$PATH; }
set_up() { ok setup --dir "$HOME/$S" --storage "$1"; STORE=$HOME/$S; mkdir -p work; cd work || exit 1; }
config() { cat "$HOME/.config/handoff/config"; }

test_new_git_store() {
  ok setup; has "$OUT" "not set up"; has "$OUT" "git: installed"
  set_up git; eq "$ERR" ""; has "$OUT" "store: $STORE"; has "$OUT" "storage: local git"
  eq "$(config)" "dir=$STORE"
  save_ok t; eq "$ERR" ""; eq "$(commits)" 1
  ok setup; has "$OUT" "1 open thread in the store"
}

test_new_plain_store() {
  set_up plain; has "$OUT" "storage: plain folder"; [ ! -e "$STORE/.git" ] || fail "made a repository"
  save_ok t; save_ok t two; eq "$ERR" ""; [ -d "$STORE/.history" ] || fail "no history"
}

test_tilde_spaces_and_trailing_slash() {
  # shellcheck disable=SC2088  # The script expands the tilde itself.
  ok setup --dir '~/My Notes/handoffs/' --storage git; eq "$(config)" "dir=$HOME/My Notes/handoffs"
  save_ok t; ok show t; ok list; has "$OUT" "$HOME/My Notes/handoffs/_home/t.md"
}

test_without_git_installed() {
  no_git; ok setup; has "$OUT" "git: not installed"
  set_up git; has "$ERR" "git is not installed"; has "$OUT" "plain folder"
  save_ok t; eq "$ERR" ""
}

test_bad_answers_change_nothing() {
  mkdir -p docs/a; echo x > docs/a/readme.txt; mkdir -p vault/notes; echo "# Note" > vault/notes/n.md
  before=$(find . | sort)
  for args in "--dir rel --storage git" "--dir $HOME --storage git" "--dir / --storage git" "--dir ${HOME%/*} --storage git" \
    "--dir $HOME/a/../b --storage git" "--dir $HOME/x" "--storage git" "--dir $HOME/x --storage zip" "--dir" "--what" \
    "--dir $HOME/docs --storage git" "--dir $HOME/vault --storage git" "--dir $HOME/x --storage plain --remote r" \
    "--dir $HOME/x --storage git --remote https://u:p@example.com/r.git" "--dir $HOME/x --storage git --remote --upload-pack=x" \
    "--dir $HOME/x --storage git --remote https://u:p@example.com" "--dir $HOME/x --storage git --remote ssh://u:p@example.com/r.git"; do
    # shellcheck disable=SC2086
    bad setup $args; [ -n "$ERR" ] || fail "no message for $args"; hasnt "$ERR" "u:p"
  done
  eq "$(find . | sort)" "$before"
}

test_a_folder_of_another_user_is_refused() {
  local dir found=
  for dir in /var/empty /srv /mnt; do [ -d "$dir" ] && [ ! -O "$dir" ] && [ -z "$(ls -A "$dir")" ] && found=$dir; done
  dir=$found
  [ -n "$dir" ] || return 0
  bad setup --dir "$dir" --storage plain; has "$ERR" "another user"; [ ! -e "$HOME/.config" ] || fail "config written"
}

test_existing_store_keeps_every_thread() {
  set_up git; save_ok a; save_ok b; ok done b <<< x; before=$(tree "$STORE")
  rm "$HOME/.config/handoff/config"
  ok setup --dir "$STORE" --storage git; eq "$ERR" ""; eq "$(tree "$STORE")" "$before"; eq "$(commits)" 3
  ok setup --dir "$STORE" --storage git; eq "$(tree "$STORE")" "$before"; ok list; has "$OUT" "a (saved"
}

test_an_existing_repository_that_can_run_commands_asks_first() {
  local setting
  mkdir "$HOME/there"
  for setting in filter.x.clean core.sshCommand remote.origin.receivepack credential.helper include.path; do
    rm -rf "$HOME/there/.git"; git -C "$HOME/there" init -q; git -C "$HOME/there" config "$setting" "touch $TMP/ran"
    h setup --dir "$HOME/there" --storage git; eq $CODE 3 "$setting"
    has "$(printf '%s' "$OUT" | tr '[:upper:]' '[:lower:]')" "$(printf '%s' "$setting" | tr '[:upper:]' '[:lower:]')"
    [ ! -e "$HOME/.config" ] || fail "config written"
  done
  mv there/.git there/.git-off; h setup --dir "$HOME/there" --storage plain; eq $CODE 3 "git turned off"
  mv there/.git-off elsewhere; echo "gitdir: $HOME/elsewhere" > there/.git; h setup --dir "$HOME/there" --storage git; eq $CODE 3 "a .git file"
  rm there/.git; git -C there init -q; echo "$HOME/elsewhere" > there/.git/commondir; h setup --dir "$HOME/there" --storage git; eq $CODE 3 commondir
  rm there/.git/commondir; git -C there config core.sshCommand ssh; ok setup --dir "$HOME/there" --storage git --yes; save_ok t; eq "$ERR" ""
}

test_a_clone_of_the_store_is_accepted() {
  set_up git; save_ok t; git clone -q "$STORE" "$HOME/clone"; git -C "$HOME/clone" config user.name Sam
  rm "$HOME/.config/handoff/config"; ok setup --dir "$HOME/clone" --storage git; ok show t
}

test_store_inside_a_repository_warns() {
  repo outer; ok setup --dir "$HOME/outer/store" --storage plain; has "$ERR" "inside the repository $HOME/outer"
}

run_tests
