#!/usr/bin/env bats

load test_helper

ESC=$'\033'
TAB=$'\t'

# cmd_validate drives the command; cmd_apply is sourced so the happy-path
# test can lay down a fully applied configuration first.
setup_validate_command() {
  source "$PROJECT_ROOT/lib/commands/validate.sh"
  source "$PROJECT_ROOT/lib/commands/apply.sh"
}

@test "validate fails when git-auto-switch is not initialized" {
  setup_validate_command

  run cmd_validate <<< ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"Not initialized"* ]]
}

@test "validate warns when no accounts are configured" {
  init_state
  save_state
  setup_validate_command

  run cmd_validate <<< ""
  [ "$status" -eq 0 ]
  [[ "$output" == *"No accounts configured"* ]]
  [[ "$output" == *"0 errors, 1 warning"* ]]
}

@test "validate fails when account artifacts were never applied" {
  create_test_state
  save_state
  setup_validate_command

  # Decline the per-account SSH connection test.
  run cmd_validate <<< "n"
  [ "$status" -eq 1 ]
  [[ "$output" == *"error${TAB}ssh key${TAB}missing: $HOME/.ssh/id_personal"* ]]
  [[ "$output" == *"Validation failed"* ]]
}

@test "validate passes on a fully applied configuration" {
  create_test_state
  save_state
  setup_validate_command

  # Satisfy every cmd_validate check: key file, workspace dir, applied
  # SSH/git configs and the installed pre-commit hook.
  touch "$HOME/.ssh/id_personal"
  mkdir -p "$HOME/workspace/personal"
  cmd_apply

  run cmd_validate <<< "n"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Validation passed: 0 errors"* ]]
}

@test "validate matches the SSH alias as a whole Host pattern (issue #214)" {
  init_state
  add_account "$(account_json \
    --arg id "a" --arg name "A" --arg ssh_alias "gh-a" \
    --arg ssh_key_path "$HOME/.ssh/id_a" \
    --argjson workspaces '["'"$HOME"'/workspace/a"]' \
    --arg git_name "A" --arg git_email "a@example.com")"
  save_state
  setup_validate_command

  # Lines that do not configure gh-a.
  local line
  for line in "Host gh-a2" "Host my-gh-a" "Host other gh-a2" "# Host gh-a" \
    "Host other # gh-a" "HostName gh-a"; do
    printf '%s\n  User git\n' "$line" > "$SSH_CONFIG"
    run cmd_validate <<< "n"
    [ "$status" -eq 1 ]
    [[ "$output" == *"error${TAB}ssh config${TAB}no Host gh-a entry in $SSH_CONFIG"* ]]
  done

  # Hand-written forms of the same entry.
  for line in "Host gh-a" "Host gh-a other" "Host other gh-a" "Host   gh-a  " \
    $'Host\tgh-a\tother' $'  \tHost gh-a' "Host gh-a # mine" $'Host gh-a\r'; do
    printf 'Host gh-a2\n  User git\n%s\n  User git\n' "$line" > "$SSH_CONFIG"
    run cmd_validate <<< "n"
    [[ "$output" == *"ok${TAB}ssh config${TAB}Host gh-a"* ]]
  done
}

@test "validate reads the SSH alias literally, not as a regex (issue #214)" {
  setup_validate_command

  printf 'Host ghXa\n' > "$SSH_CONFIG"
  run _validate_ssh_host_entry "gh.a"
  [ "$status" -eq 1 ]
  printf 'Host gh.a\n' > "$SSH_CONFIG"
  run _validate_ssh_host_entry "gh.a"
  [ "$status" -eq 0 ]

  # No SSH config at all counts as a missing entry.
  rm -f "$SSH_CONFIG"
  run _validate_ssh_host_entry "gh.a"
  [ "$status" -ne 0 ]
}

@test "validate --help prints usage without validating (issue #214)" {
  create_test_state
  save_state

  run_gas validate --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas validate [options]"* ]]
  [[ "$output" != *"gas config"* ]]
}

@test "validate rejects unknown flags and arguments (issue #214)" {
  run_gas validate --bogus
  assert_usage_error validate "Unknown option for 'validate': --bogus"
  run_gas validate --yes extra
  assert_usage_error validate "Unexpected extra argument for 'validate': extra"
}

# --- output modes (issue #219) ----------------------------------------------

# A configuration on which only the workspace directory is missing.
create_applied_state() {
  create_test_state
  save_state
  setup_validate_command
  touch "$HOME/.ssh/id_personal"
  cmd_apply
}

# personal_records — the checks of create_applied_state, as piped records.
personal_records() {
  local section="account:personal"
  printf '%s\t%s\t%s\t%s\n' \
    state ok "gas config" "$CONFIG_FILE" \
    "$section" ok "ssh key" "$HOME/.ssh/id_personal" \
    "$section" ok "ssh config" "Host gh-personal" \
    "$section" ok "git config" "$HOME/.gitconfig-personal" \
    "$section" warning "workspace" "missing: $HOME/workspace/personal" \
    "$section" ok "includeIf" "gitdir:$HOME/workspace/personal/" \
    "$section" skipped "ssh connection" "not tested; pass --check-ssh to test it" \
    hook ok "pre-commit" "$HOOKS_DIR/pre-commit"
}

# assert_json_counts <errors> <warnings> — $output is one JSON document whose
# counts are these and match its list of checks.
assert_json_counts() {
  jq -e --argjson errors "$1" --argjson warnings "$2" '
    (keys == ["checks", "errors", "warnings"]) and
    (.checks | length > 0 and all(keys == ["check", "detail", "section", "status"])) and
    .errors == $errors and .warnings == $warnings and
    ([.checks[] | select(.status == "error")] | length) == $errors and
    ([.checks[] | select(.status == "warning")] | length) == $warnings
  ' <<< "$output"
}

@test "validate prints one record per check when piped, the summary on stderr (issue #219)" {
  create_applied_state

  COLUMNS=40 run_gas validate
  [ "$status" -eq 0 ]
  [ "$output" = "$(personal_records)" ]
  [[ "$output$stderr" != *"$ESC"* ]]
  [[ "$stderr" == *"Validation passed: 0 errors, 1 warning" ]]

  COLUMNS=200 run_gas validate
  [ "$output" = "$(personal_records)" ]
}

@test "validate --json counts match the checks and set the exit code (issue #219)" {
  # A warning alone: exit 0.
  create_applied_state
  FORCE_COLOR=1 run_gas validate --json
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [[ "$output" != *"$ESC"* ]]
  assert_json_counts 0 1
  [ "$(jq -r '.checks[] | [.section, .status, .check, .detail] | join("\t")' <<< "$output")" = "$(personal_records)" ]

  # Errors: exit 1.
  rm "$HOME/.ssh/id_personal" "$HOME/.gitconfig-personal"
  run_gas validate --json
  [ "$status" -eq 1 ]
  assert_json_counts 2 1
}

@test "validate --json without accounts reports a warning (issue #219)" {
  init_state
  save_state

  run_gas validate --json
  [ "$status" -eq 0 ]
  assert_json_counts 0 1
  [ "$(jq -r '.checks[1].detail' <<< "$output")" = "No accounts configured; run 'gas add' to add one" ]
}

@test "validate exits 1 on a state error without accounts (issue #219)" {
  init_state
  STATE_JSON=$(jq '.version = ""' <<< "$STATE_JSON")
  save_state

  run_gas validate
  [ "$status" -eq 1 ]
  [[ "$output" == "state${TAB}error${TAB}gas config${TAB}Missing version field in state"* ]]
  [[ "$stderr" == *"Validation failed: 1 error, 1 warning"* ]]
}

@test "validate reports every state problem as its own check (issue #219)" {
  create_test_state
  STATE_JSON=$(jq '.accounts[0].git_email = "nobody" | .accounts += [.accounts[0] | .id = "b"]' <<< "$STATE_JSON")
  save_state

  run_gas validate --json
  [ "$status" -eq 1 ]
  [ "$(jq -r '.checks[] | select(.section == "state") | .status + " " + .detail' <<< "$output")" = \
    "error Account 'personal' has invalid email: nobody
error Account 'b' has invalid email: nobody
error Duplicate workspace: $HOME/workspace/personal
error Overlapping workspaces: $HOME/workspace/personal and $HOME/workspace/personal
error Duplicate SSH alias: gh-personal" ]
}

@test "validate reports each hook problem once (issue #219)" {
  create_applied_state
  local hook_checks='.checks[] | select(.section == "hook") | .status + " " + .detail'

  # Another hooks path that the user kept is a warning, not an error.
  git config --global core.hooksPath /other/hooks
  run_gas validate --json
  [ "$status" -eq 0 ]
  assert_json_counts 0 2
  [[ "$(jq -r "$hook_checks" <<< "$output")" == "ok $HOOKS_DIR/pre-commit"$'\n'"warning Global core.hooksPath is '/other/hooks' (preserved)"* ]]

  git config --global --unset core.hooksPath
  chmod -x "$HOOKS_DIR/pre-commit"
  run_gas validate --json
  [ "$status" -eq 1 ]
  [ "$(jq -r "$hook_checks" <<< "$output")" = "error Pre-commit hook is not executable: $HOOKS_DIR/pre-commit
error Global hooks path not configured, expected: $HOOKS_DIR" ]

  rm "$HOOKS_DIR/pre-commit"
  run_gas validate --json
  [ "$status" -eq 1 ]
  assert_json_counts 2 1
}

@test "validate --check-ssh records the SSH message, with progress on stderr (issue #219)" {
  create_applied_state
  local bin="$TEST_TEMP_DIR/bin"
  mkdir -p "$bin"
  cat > "$bin/ssh" <<'EOF'
#!/bin/sh
printf 'Warning: one\r\nPermission denied\r\n' >&2
exit 255
EOF
  chmod +x "$bin/ssh"

  PATH="$bin:$PATH" run_gas validate --json --check-ssh
  [ "$status" -eq 1 ]
  assert_json_counts 1 1
  [ "$(jq -r '.checks[] | select(.check == "ssh connection").detail' <<< "$output")" = \
    "SSH connection failed for Personal: Warning: one Permission denied" ]
  [[ "$stderr" == *"Testing SSH connection for Personal..."* ]]

  printf '#!/bin/sh\necho "Hi octo! You have successfully authenticated"\nexit 1\n' > "$bin/ssh"
  PATH="$bin:$PATH" run_gas validate --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"ok${TAB}ssh connection${TAB}SSH connection successful for Personal (GitHub user: octo)"* ]]
}

@test "validate counts a check that fails without a message as an error (issue #219)" {
  create_applied_state
  validate_hook() { return 3; }

  run cmd_validate --no-prompt
  [ "$status" -eq 1 ]
  [[ "$output" == *"hook${TAB}error${TAB}pre-commit${TAB}failed with status 3"* ]]
}

@test "validate draws one box with a section per account (issue #219)" {
  create_applied_state

  LC_ALL=C.UTF-8 COLUMNS=200 FORCE_COLOR=1 run_gas validate
  [ "$status" -eq 0 ]
  [[ "$output" == *"$ESC["* ]]
  local plain
  plain="$(sed "s/$ESC\[[0-9;]*m//g" <<< "$output")"
  [[ "${plain%%$'\n'*}" == "╭─┐configuration validation┌─"*"╮" ]]
  [ "$(grep -o '^├─┐[a-z:]*' <<< "$plain")" = "├─┐state
├─┐account:personal
├─┐hook" ]
  [ "$(grep -Ec '^│ status +check +detail +│$' <<< "$plain")" -eq 1 ]
  grep -Eq '^│ ● ok +ssh key +~/.ssh/id_personal +│$' <<< "$plain"
  grep -Eq '^│ ▲ warning +workspace +missing: ~/workspace/personal +│$' <<< "$plain"
  grep -Eq '^│ ● ok +includeIf +gitdir:~/workspace/personal/ +│$' <<< "$plain"
  grep -Eq '^│ skipped +ssh connection +not tested' <<< "$plain"
  grep -Eq '^│ 0 errors · 1 warning +│$' <<< "$plain"
}

@test "validate keeps the detail of a problem when the column is hidden (issue #219)" {
  create_applied_state
  rm "$HOME/.ssh/id_personal"

  LC_ALL=C COLUMNS=60 FORCE_COLOR=1 run_gas validate
  [ "$status" -eq 1 ]
  local plain
  plain="$(sed "s/$ESC\[[0-9;]*m//g" <<< "$output")"
  [[ "$plain" == *"hidden: detail - all fields: --json"* ]]
  [[ "$plain" == *"+-[problems]-"* ]]
  [[ "$plain" == *"account:personal ssh key: missing: ~/.ssh/id_personal"* ]]
  [[ "$plain" == *"account:personal workspace: missing:"* ]]
  [[ "$plain" == *"1 error - 1 warning"* ]]
  [ -z "$(awk 'length($0) > 60' <<< "$plain")" ]

  # Wide enough for the column: no second list.
  LC_ALL=C COLUMNS=200 FORCE_COLOR=1 run_gas validate
  [[ "$output" != *"problems"* ]]
}

@test "validate asks for the SSH test on a terminal, but not with --json (issue #219)" {
  create_applied_state
  local input="$TEST_TEMP_DIR/input"
  printf 'n\n' > "$input"

  run run_pty "$input" bash "$PROJECT_ROOT/git-auto-switch" validate
  [ "$status" -ne 127 ] || skip "no PTY driver"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Test SSH connection for Personal? [y/N]"* ]]

  # Ctrl-D counts as a no, and the checks still print.
  printf '\004' > "$input"
  run run_pty "$input" bash "$PROJECT_ROOT/git-auto-switch" validate
  [ "$status" -eq 0 ]
  [[ "$output" == *"skipped"*"ssh connection"* ]]
  [[ "$output" == *"Validation passed: 0 errors, 1 warning"* ]]

  run run_pty "$input" bash "$PROJECT_ROOT/git-auto-switch" validate --json
  [ "$status" -eq 0 ]
  [[ "$output" != *"Test SSH connection for"* ]]
}

@test "validate finds the includeIf entry of a workspace with regex characters (issue #219)" {
  init_state
  add_account "$(account_json \
    --arg id "a" --arg name "A" --arg ssh_alias "gh-a" \
    --arg ssh_key_path "$HOME/.ssh/id_a" \
    --argjson workspaces '["'"$HOME"'/work[1]"]' \
    --arg git_name "A" --arg git_email "a@example.com")"
  save_state
  setup_validate_command

  printf '[includeIf "gitdir:%s/"]\n' "$HOME/work[1]" > "$GIT_CONFIG"
  run cmd_validate --no-prompt
  [[ "$output" == *"ok${TAB}includeIf${TAB}gitdir:$HOME/work[1]/"* ]]
}

@test "validate reports an id that is another account's SSH alias (issue #266)" {
  local accounts detail="SSH alias 'b' of account 'a' is also the id of account 'b'; run 'gas update b --name <new-name>', or change the alias in $CONFIG_FILE"
  accounts='[{"id": "a", "name": "A", "ssh_alias": "b", "git_email": "a@example.com", "workspaces": ["~/a"]},
    {"id": "b", "name": "B", "ssh_alias": "gh-b", "git_email": "b@example.com", "workspaces": ["~/b"]}]'
  init_state
  local order
  for order in . reverse; do
    STATE_JSON=$(jq --argjson accounts "$accounts" ".accounts = (\$accounts | $order)" <<< "$STATE_JSON")
    save_state
    run_gas validate --json
    [ "$status" -eq 1 ]
    [ "$(jq -r '.checks[] | select(.section == "state") | .status + " " + .detail' <<< "$output")" = "error $detail" ]
  done
}

@test "validate accepts an account whose SSH alias is its own id (issue #266)" {
  create_test_state
  STATE_JSON=$(jq '.accounts[0].ssh_alias = "personal"' <<< "$STATE_JSON")
  run validate_state
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
