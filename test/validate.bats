#!/usr/bin/env bats

load test_helper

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
  [[ "$output" == *"0 errors, 1 warnings"* ]]
}

@test "validate fails when account artifacts were never applied" {
  create_test_state
  save_state
  setup_validate_command

  # Decline the per-account SSH connection test.
  run cmd_validate <<< "n"
  [ "$status" -eq 1 ]
  [[ "$output" == *"SSH key missing"* ]]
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
    [[ "$output" == *"SSH config entry missing for gh-a"* ]]
  done

  # Hand-written forms of the same entry.
  for line in "Host gh-a" "Host gh-a other" "Host other gh-a" "Host   gh-a  " \
    $'Host\tgh-a\tother' $'  \tHost gh-a' "Host gh-a # mine" $'Host gh-a\r'; do
    printf 'Host gh-a2\n  User git\n%s\n  User git\n' "$line" > "$SSH_CONFIG"
    run cmd_validate <<< "n"
    [[ "$output" == *"SSH config entry exists for gh-a"* ]]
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
  [[ "$output" != *"Configuration Validation"* ]]
}

@test "validate rejects unknown flags and arguments (issue #214)" {
  run_gas validate --bogus
  assert_usage_error validate "Unknown option for 'validate': --bogus"
  run_gas validate --yes extra
  assert_usage_error validate "Unexpected extra argument for 'validate': extra"
}
