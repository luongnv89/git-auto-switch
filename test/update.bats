#!/usr/bin/env bats

load test_helper

# setup_applied_accounts — two applied accounts, `personal` and `work`, each
# with a repository in its workspace. $before holds the config of `personal`.
setup_applied_accounts() {
  seed_known_hosts
  touch "$HOME/.ssh/id_personal" "$HOME/.ssh/id_work"
  create_test_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
  save_state
  git init -q "$HOME/workspace/personal/repo"
  git -C "$HOME/workspace/personal/repo" remote add origin git@github.com:o/r.git
  git init -q "$HOME/workspace/work/repo"
  run_gas apply
  [ "$status" -eq 0 ]
  before="$(account_of personal)"
}

# account_of <id> — the account as config.json holds it, keys sorted.
account_of() {
  jq -S --arg id "$1" '.accounts[] | select(.id == $id)' "$CONFIG_FILE"
}

email_in() {
  git -C "$1" config user.email
}

# assert_refused <message> — the last run_gas exited 1 with the message, and
# config.json is still the copy in $TEST_TEMP_DIR/config.
assert_refused() {
  [ "$status" -eq 1 ] &&
    [[ "$stderr" == *"$1"* ]] &&
    cmp "$CONFIG_FILE" "$TEST_TEMP_DIR/config"
}

@test "update --add-workspace gives the folder the account's identity (issue #224)" {
  setup_applied_accounts
  git init -q "$HOME/my clients/repo"

  run_gas update personal --add-workspace "$HOME/my clients"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Account 'personal' updated successfully!"* ]]
  [[ "$stderr" != *"does not exist yet"* ]]
  [ "$(email_in "$HOME/my clients/repo")" = "john@personal.com" ]
  [ "$(email_in "$HOME/workspace/personal/repo")" = "john@personal.com" ]
  # Everything else in the account is as it was.
  [ "$(account_of personal)" = "$(jq -S --arg ws "$HOME/my clients" '.workspaces += [$ws]' <<< "$before")" ]
  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 2 ]
}

@test "update --add-workspace warns about a missing folder and still adds it (issue #269)" {
  setup_applied_accounts

  run_gas update personal --add-workspace "$HOME/later"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Workspace does not exist yet: $HOME/later"* ]]
  [ "$(account_of personal | jq -c .workspaces)" = "[\"$HOME/workspace/personal\",\"$HOME/later\"]" ]
}

@test "update --remove-workspace takes the folder out and keeps its files (issue #224)" {
  setup_applied_accounts
  git init -q "$HOME/clients/repo"
  run_gas update personal --add-workspace "~/clients"
  [[ "$stderr" != *"does not exist yet"* ]]
  [ "$(email_in "$HOME/clients/repo")" = "john@personal.com" ]

  # Written differently from the stored ~/clients.
  run_gas update personal --remove-workspace "$HOME/clients/"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Removed workspaces no longer in config.json"*"- $HOME/clients"* ]]
  run email_in "$HOME/clients/repo"
  [ "$status" -eq 1 ]
  [ -d "$HOME/clients/repo/.git" ]
  [ "$(account_of personal)" = "$before" ]
}

@test "update --remove-workspace does not ask again on a terminal (issue #224)" {
  setup_applied_accounts
  run_gas update personal --add-workspace "$HOME/clients"
  : > "$TEST_TEMP_DIR/keys"

  run run_pty "$TEST_TEMP_DIR/keys" bash "$PROJECT_ROOT/git-auto-switch" \
    update personal --remove-workspace "$HOME/clients"
  if [ "$status" -eq 127 ]; then skip "no PTY driver"; fi
  [ "$status" -eq 0 ]
  [[ "$output" != *"[y/N]"* ]]
  run grep -F "$HOME/clients" "$GIT_CONFIG"
  [ "$status" -eq 1 ]
}

@test "update moves an account to another folder in one call (issue #224)" {
  setup_applied_accounts
  git init -q "$HOME/new/repo"

  run_gas update personal --add-workspace "$HOME/new" --remove-workspace "$HOME/workspace/personal"
  [ "$status" -eq 0 ]
  [ "$(account_of personal | jq -c .workspaces)" = "[\"$HOME/new\"]" ]
  [ "$(email_in "$HOME/new/repo")" = "john@personal.com" ]
}

@test "update --name renames the account and keeps the rest (issue #224)" {
  setup_applied_accounts

  # Looked up by SSH alias, which a rename does not change.
  run_gas update gh-personal --name Home_Lab
  [ "$status" -eq 0 ]
  [[ "$output" == *"Account 'personal' now has the id 'homelab'"* ]]
  [ "$(account_of homelab)" = "$(jq -S '.id = "homelab" | .name = "Home_Lab"' <<< "$before")" ]
  [ -z "$(account_of personal)" ]
  [ ! -e "$HOME/.gitconfig-personal" ]
  [ "$(email_in "$HOME/workspace/personal/repo")" = "john@personal.com" ]
  [ "$(git -C "$HOME/workspace/personal/repo" remote get-url origin)" = "git@gh-personal:o/r.git" ]
  [ "$(email_in "$HOME/workspace/work/repo")" = "john@work.com" ]
}

@test "update --name with the same id keeps the account's Git config (issue #224)" {
  setup_applied_accounts

  run_gas update personal --name PERSONAL
  [ "$status" -eq 0 ]
  [ "$(account_of personal)" = "$(jq -S '.name = "PERSONAL"' <<< "$before")" ]
  [ "$(email_in "$HOME/workspace/personal/repo")" = "john@personal.com" ]
}

@test "a rename keeps a Git config that both ids share (issue #224)" {
  setup_applied_accounts
  # Stands in for Work -> work on a file system that ignores case.
  ln -s .gitconfig-personal "$HOME/.gitconfig-home"

  run_gas update personal --name home
  [ "$status" -eq 0 ]
  [ "$(email_in "$HOME/workspace/personal/repo")" = "john@personal.com" ]
}

@test "update --git-name and --git-email change the identity (issue #224)" {
  setup_applied_accounts

  run_gas update personal --git-email new@personal.com --git-name "Zoë O'Neil"
  [ "$status" -eq 0 ]
  [ "$(email_in "$HOME/workspace/personal/repo")" = "new@personal.com" ]
  [ "$(git -C "$HOME/workspace/personal/repo" config user.name)" = "Zoë O'Neil" ]
  [ "$(account_of personal)" = "$(jq -S '.git_email = "new@personal.com" | .git_name = "Zoë O'"'"'Neil"' <<< "$before")" ]
}

@test "a rename keeps the identity when the apply step fails or keeps the old block (issue #224)" {
  setup_applied_accounts
  # Apply stops at a missing key it cannot ask about.
  rm "$HOME/.ssh/id_work"
  run_gas update personal --name home
  [ "$status" -eq 1 ]
  [ "$(email_in "$HOME/workspace/personal/repo")" = "john@personal.com" ]
  touch "$HOME/.ssh/id_work"

  # A workspace that only the managed block has: the user keeps the block.
  local content
  content="$(< "$GIT_CONFIG")"
  printf '%s\n' "${content%"$MARKER_END"*}[includeIf \"gitdir:$HOME/other/\"]" \
    "  path = ~/.gitconfig-work" "$MARKER_END" > "$GIT_CONFIG"
  printf 'n\n' > "$TEST_TEMP_DIR/keys"
  run run_pty "$TEST_TEMP_DIR/keys" bash "$PROJECT_ROOT/git-auto-switch" update work --name job
  if [ "$status" -eq 127 ]; then skip "no PTY driver"; fi
  [ "$status" -eq 0 ]
  [[ "$output" == *"Kept $HOME/.gitconfig-work"* ]]
  [ "$(email_in "$HOME/workspace/work/repo")" = "john@work.com" ]
}

@test "a refused update leaves config.json as it was (issue #224)" {
  setup_applied_accounts
  cp "$CONFIG_FILE" "$TEST_TEMP_DIR/config"

  run_gas update nobody --name x
  assert_refused "Account 'nobody' not found"
  run_gas update personal --remove-workspace "$HOME/workspace/personal"
  assert_refused "Account 'personal' needs at least one workspace"
  run_gas update personal --remove-workspace "$HOME/workspace"
  assert_refused "Account 'personal' has no workspace '$HOME/workspace'"
  run_gas update personal --add-workspace "$HOME/workspace/work/sub"
  assert_refused "Overlapping workspaces"
  run_gas update personal --add-workspace clients
  assert_refused "Workspace 'clients' is not an absolute path"
  local path
  for path in "$HOME//x" "$HOME/a/../x" "$HOME/x/.." "$HOME/./x" "~/x/."; do
    run_gas update personal --add-workspace "$path"
    assert_refused "Workspace '$path' contains"
  done
  run_gas update personal --add-workspace '/a"b'
  assert_refused "Invalid workspace path"
  run_gas update personal --name "two words"
  assert_refused "Invalid account name 'two words'"
  run_gas update personal --name Work
  assert_refused "account 'work' already uses 'work'"
  run_gas update personal --name GH-work
  assert_refused "account 'work' already uses 'gh-work'"
  # The valid part of a call is not saved either.
  run_gas update personal --git-name "New Name" --git-email nope
  assert_refused "Invalid email format: nope"
}

@test "update checks its arguments before it reads the config (issue #224)" {
  local args
  run_gas update
  assert_usage_error update "Missing account for 'update'"
  run_gas update "" --name x
  assert_usage_error update "Missing account for 'update'"
  run_gas update personal
  assert_usage_error update "Nothing to update for 'personal'"
  run_gas update personal work --name x
  assert_usage_error update "Unexpected extra argument for 'update': work"
  run_gas update personal --ssh-alias x
  assert_usage_error update "Unknown option for 'update': --ssh-alias"
  for args in --name --git-name --git-email --add-workspace --remove-workspace; do
    run_gas update personal "$args"
    assert_usage_error update "Missing value for '$args'"
    run_gas update personal "$args" ""
    assert_usage_error update "Missing value for '$args'"
    run_gas update personal "$args" --help
    assert_usage_error update "Missing value for '$args'"
  done

  run_gas update personal --name x
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"error: Not initialized"* ]]
}

@test "update --name repairs an id that is another account's SSH alias (issue #266)" {
  setup_applied_accounts
  # An edited config.json: the lookup takes the id, whichever account is first.
  STATE_JSON=$(jq '.accounts[0].ssh_alias = "work"' "$CONFIG_FILE")
  save_state

  run_gas update work --name job
  [ "$status" -eq 0 ]
  [ "$(jq -c '[.accounts[].id]' "$CONFIG_FILE")" = '["personal","job"]' ]
  [ "$(account_of job | jq -r .git_email)" = "john@work.com" ]
}
