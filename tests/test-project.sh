. "$(dirname "$0")/lib.sh"

# project_is <name>: what list calls the project of the current directory
project_is() { ok list; eq "${OUT%%:*}" "$1" "project in $PWD"; }
dir_is() { ok show "$1"; has "$OUT" "${NL}dir: $2$NL"; }

test_repository_with_remote() {
  plain_store; repo code/shop https://example.com/acme/shop.git
  mkdir -p code/shop/src/deep; cd code/shop/src/deep || exit 1
  project_is example.com__acme__shop
  save_ok t; dir_is t "$HOME/code/shop"
}

test_repository_without_remote() {
  plain_store; repo Code/My-Shop; mkdir Code/My-Shop/src; cd Code/My-Shop/src || exit 1
  project_is code__my-shop
  save_ok t; dir_is t "$HOME/Code/My-Shop"
}

test_no_git() {
  plain_store; mkdir -p notes/2026; cd notes/2026 || exit 1
  project_is notes__2026
  save_ok t; dir_is t "$HOME/notes/2026"
  has "$OUT" "${NL}branch:${NL}head:${NL}saved: "
}

test_git_not_installed() {
  plain_store; repo code/shop https://example.com/acme/shop.git; cd code/shop || exit 1
  mkdir "$TMP/bin"; printf '#!/bin/sh\nexit 127\n' > "$TMP/bin/git"; chmod +x "$TMP/bin/git"
  PATH=$TMP/bin:$PATH
  project_is code__shop
  save_ok t; eq "$ERR" ""
}

test_folder_that_only_contains_repositories() {
  plain_store; repo code/shop https://example.com/acme/shop.git; cd code || exit 1
  project_is code
}

test_repository_without_commits() {
  plain_store; mkdir new; git -C new init -q; cd new || exit 1
  save_ok t; dir_is t "$HOME/new"; has "$OUT" "${NL}head:$NL"
}

test_worktrees_share_one_project_and_dir() {
  plain_store
  for origin in https://example.com/acme/shop.git ""; do
    rm -rf shop tree; repo shop $origin
    g -C shop worktree add -q -b side "$HOME/tree"
    (cd shop && ok list && echo "${OUT%%:*}" > "$TMP/main")
    mkdir tree/sub; cd tree/sub || exit 1
    project_is "$(cat "$TMP/main")"
    save_ok from-tree; dir_is from-tree "$HOME/shop"; has "$OUT" "branch: side"
    cd "$HOME/shop" || exit 1
    ok list; has "$OUT" from-tree
    save_ok from-tree; dir_is from-tree "$HOME/shop"; has "$OUT" "branch: main"
    cd "$HOME" || exit 1
  done
}

test_save_from_a_worktree_that_is_later_removed() {
  plain_store; repo shop; g -C shop worktree add -q -b side "$HOME/tree"
  (cd tree && save_ok t)
  g -C shop worktree remove --force "$HOME/tree"
  cd shop || exit 1
  dir_is t "$HOME/shop"
  save_ok t; dir_is t "$HOME/shop"
}

test_worktree_of_a_bare_repository() {
  plain_store; repo seed; git clone -q --bare seed shop.git; git -C shop.git remote remove origin
  g -C shop.git worktree add -q "$HOME/one" main; g -C shop.git worktree add -q -b two "$HOME/two"
  (cd one && save_ok t)
  cd two || exit 1
  ok list; has "$OUT" "t (saved"
}

test_submodule_is_its_own_project() {
  plain_store; repo lib; repo app
  g -C app -c protocol.file.allow=always submodule --quiet add "$HOME/lib" vendor/lib
  git -C app/vendor/lib remote remove origin
  cd app/vendor/lib || exit 1
  project_is app__vendor__lib
}

test_later_saves_keep_dir() {
  plain_store; repo one https://example.com/acme/shop.git; repo two https://example.com/acme/shop.git
  (cd one && save_ok t)
  cd two || exit 1
  save_ok t; dir_is t "$HOME/one"
}

test_same_thread_name_in_two_projects() {
  plain_store; mkdir a b
  (cd a && save_ok t A "# from a"); (cd b && save_ok t B "# from b")
  cd a || exit 1
  ok show t; has "$OUT" "# from a"; hasnt "$OUT" "# from b"
  ok list; hasnt "$OUT" "next: B"
  ok show "$STORE/b/t.md"; has "$OUT" "# from b"
}

test_threads_from_before_a_remote_was_added() {
  plain_store; repo shop; mkdir shop/src; g -C shop worktree add -q -b side "$HOME/tree"
  (cd shop && save_ok early && save_ok both Old)
  git -C shop remote add origin https://example.com/acme/shop.git
  for d in shop shop/src tree; do (cd $d && ok list && has "$OUT" "example.com__acme__shop: 2 open" && has "$OUT" "$STORE/shop/early.md") || exit 1; done
  cd shop || exit 1
  ok show early; has "$OUT" "file: $STORE/shop/early.md"
  save_ok early Again
  eq "$(tree "$STORE/shop")$(ls "$STORE")" "./both.md$NL./early.mdshop" "saved in place"
  mkdir "$STORE/other"; cp "$STORE/shop/both.md" "$STORE/other/both.md"
  bad show both; has "$ERR" "$STORE/other/both.md"; has "$ERR" "$STORE/shop/both.md"
}

test_home_behind_a_symlink() {
  mv "$HOME" "$TMP/realhome"; ln -s "$TMP/realhome" "$HOME"; cd "$HOME" || exit 1
  plain_store; repo code/shop
  cd "$HOME/code/shop" || exit 1; project_is code__shop
  cd "$TMP/realhome/code/shop" || exit 1; project_is code__shop
  save_ok t; dir_is t "$TMP/realhome/code/shop"
  # A dir written through the symlink still matches.
  mkdir "$STORE/other"; sed "s|^dir: .*|dir: $HOME/code/shop|" "$STORE/code__shop/t.md" > "$STORE/other/linked.md"
  ok list; has "$OUT" linked
}

test_directories_outside_home() {
  plain_store; mkdir -p "$TMP/Out side/a"; cd "$TMP/Out side/a" || exit 1
  want=$(pwd -P | sed 's|^/||; s|/|__|g' | tr '[:upper:]' '[:lower:]')
  project_is "$want"
  save_ok t; ok show t
  cd / || exit 1; project_is _root
}

test_unusual_directories() {
  plain_store
  project_is _home
  mkdir -p .config/app .history; (cd .config/app && project_is .config__app && save_ok t && ok show t && ok show "$STORE/.config__app/t.md") || exit 1
  (cd .history && project_is _.history) || exit 1
  long=$(printf 'd%.0s' $(seq 1 120)); mkdir -p "$long/$long/$long"; cd "$long/$long/$long" || exit 1
  save_ok t; ok show t
}

test_a_password_in_the_remote_stays_out_of_the_name() {
  git_store; repo r; cd r || exit 1; git remote add origin x
  for url in https://sam:hunter2@example.com/shop.git https://hunter2@example.com/shop 'https://sam:a@hunter2@example.com/shop' \
    'https://sam:x#hunter2@example.com/shop.git' ssh://sam:hunter2@example.com/shop.git git@example.com:shop.git; do
    git remote set-url origin "$url"
    project_is example.com__shop
  done
  git remote set-url origin 'https://sam:hunter2#x@example.com/acme/shop.git'; project_is example.com__acme__shop
  save_ok t; hasnt "$OUT$(git -C "$STORE" log --format=%B)$(cat "$STORE"/*/t.md)" hunter2
}

test_repositories_that_look_alike_do_not_share_threads() {
  plain_store; repo shop https://example.com/acme/shop.git; (cd shop && save_ok private)
  repo other; cd other || exit 1; git remote add origin x
  while read -r url name; do
    git remote set-url origin "$url"; project_is "$name"
    ok list; hasnt "$OUT" private; ok list --hook; eq "$OUT" "" "$url"; bad show private
  done <<'URLS'
https://example.org/acme/shop.git example.org__acme__shop
git@work-alias:acme/shop.git work-alias__acme__shop
https://example.com/group/acme/shop.git example.com__group__acme__shop
ssh://git@[::1]:22/acme/shop.git [__1]__acme__shop
/srv/git/acme/shop.git srv__git__acme__shop
../acme/shop acme__shop
file:///srv/shop.git srv__shop
URLS
}

test_control_characters_in_names() {
  plain_store; repo r; cd r || exit 1
  git config remote.origin.url "https://example.com/a/b${NL}c/d$(printf '\033')[31m"
  save_ok t; eq "$ERR" ""; ok list; eq "$ERR" ""; has "$OUT" "1 open thread"; hasnt "$OUT" "$(printf '\033')"
  cd "$HOME" || exit 1; mkdir "x${NL}branch: forged$NL---${NL}forged"; cd x*forged || exit 1
  save_ok t; ok list; has "$OUT" "t (saved just now)"; hasnt "$OUT" MISSING
  ok show t; hasnt "$OUT" "${NL}branch: forged"
}

test_long_names() {
  plain_store; repo r; cd r || exit 1
  long=$(printf 'o%.0s' $(seq 1 150)); git remote add origin "https://example.com/$long/$long"
  save_ok t; ok show t
  repo "$HOME/r2" "https://example.com/$long/${long}x"; cd "$HOME/r2" || exit 1; ok list; has "$OUT" "no open threads"
  # One of these two is cut in the middle of a two-byte character, which some file systems refuse.
  wide=$(printf '\303\251%.0s' $(seq 1 55))
  for first in a ab; do
    mkdir -p "$HOME/$first/$wide/$wide"; cd "$HOME/$first/$wide/$wide" || exit 1
    save_ok t; ok show t
  done
}

test_dir_is_set_again_when_the_folder_moved() {
  plain_store; repo old https://example.com/acme/shop.git; (cd old && save_ok t)
  mv old new; cd new || exit 1
  ok list; has "$OUT" "FOLDER MISSING"; save_ok t; dir_is t "$HOME/new"; has "$OUT" "flags: none"
}

run_tests
