#!/usr/bin/env bats

load test_helper

setup_remove_command() {
  source "$PROJECT_ROOT/lib/commands/remove.sh"
  source "$PROJECT_ROOT/lib/commands/apply.sh"
}

@test "remove fails when git-auto-switch is not initialized" {
  setup_remove_command

  run cmd_remove personal <<< ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"error: Not initialized"* ]]
  [[ "$output" == *"hint: run 'gas init' first"* ]]
}

@test "remove fails when no accounts are configured" {
  init_state
  save_state
  setup_remove_command

  run cmd_remove personal <<< ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"No accounts configured"* ]]
  [[ "$output" == *"hint: run 'gas add' to add an account"* ]]
}

@test "remove fails for an unknown account id" {
  create_test_state
  save_state
  setup_remove_command

  run cmd_remove ghost <<< ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"error: Account 'ghost' not found"* ]]
  [[ "$output" == *"hint: run 'gas list' to see the account ids"* ]]

  # State is untouched.
  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 1 ]
}

@test "remove cancels when the confirmation is declined" {
  create_test_state
  save_state
  setup_remove_command

  run cmd_remove personal <<< "n"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'Account to remove\n  ID: personal\n  Name: Personal\n  Email: john@personal.com\n'* ]]
  [[ "$output" == *"cancelled"* ]]

  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 1 ]
}

@test "remove deletes the account and its per-account gitconfig" {
  create_test_state
  save_state
  setup_remove_command
  touch "$HOME/.gitconfig-personal"

  # Confirm removal, decline the reapply prompt.
  run cmd_remove personal <<< "$(printf '%s\n' "y" "n")"
  [ "$status" -eq 0 ]
  [[ "$output" == *"removed successfully"* ]]

  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 0 ]
  [ ! -f "$HOME/.gitconfig-personal" ]
}

@test "remove prompts for an account when no id is given" {
  create_test_state
  save_state
  setup_remove_command

  # Pick entry 1 from the select menu, confirm, decline reapply.
  run cmd_remove <<< "$(printf '%s\n' "1" "y" "n")"
  [ "$status" -eq 0 ]
  [[ "$output" == *"removed successfully"* ]]

  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 0 ]
}

@test "gas remove with no id prompts under the entry point's set -u" {
  create_test_state
  save_state

  # Through the real entry point (set -euo pipefail): a missing id must
  # reach the select menu, not abort on an unbound $1.
  run bash "$PROJECT_ROOT/git-auto-switch" remove <<< "$(printf '%s\n' "1" "y" "n")"
  [ "$status" -eq 0 ]
  [[ "$output" != *"unbound variable"* ]]
  [[ "$output" == *"removed successfully"* ]]

  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 0 ]
}

@test "remove reapplies configuration when the user accepts" {
  create_test_state
  save_state
  setup_remove_command

  # Confirm removal and accept reapply; with zero accounts left cmd_apply
  # is a no-op that still exercises the reapply branch.
  run cmd_remove personal <<< "$(printf '%s\n' "y" "y")"
  [ "$status" -eq 0 ]
  [[ "$output" == *"removed successfully"* ]]
  [[ "$output" == *"Nothing to apply"* ]]

  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 0 ]
}

@test "remove --help prints usage and keeps the account (issue #214)" {
  create_test_state
  save_state

  run_gas remove --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas remove [id]"* ]]

  run_gas remove personal --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas remove [id]"* ]]
  [[ "$output" != *"Account to remove"* ]]
  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 1 ]
}

@test "remove rejects unknown flags and a second id (issue #214)" {
  create_test_state
  save_state

  run_gas remove --bogus
  assert_usage_error remove "Unknown option for 'remove': --bogus"
  run_gas remove personal work
  assert_usage_error remove "Unexpected extra argument for 'remove': work"
  run_gas remove "" personal
  assert_usage_error remove "Unexpected extra argument for 'remove': personal"
  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 1 ]
}

@test "remove with an empty id opens the selection menu" {
  create_test_state
  save_state

  run bash "$PROJECT_ROOT/git-auto-switch" remove "" <<< "$(printf '%s\n' "1" "n")"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Select account to remove"* ]]
  [[ "$output" == *"cancelled"* ]]
}

@test "remove draws the account to remove as a box on a terminal (issue #220)" {
  create_test_state
  save_state
  setup_remove_command

  # The probe style_init caches when stdout is a terminal.
  GAS_TTY_1=true NO_COLOR=1 TERM=xterm LC_ALL=C COLUMNS=80 run cmd_remove personal <<< "n"
  [ "$status" -eq 0 ]
  [[ "$output" == *"+-[Account to remove]-"* ]]
  [[ "$output" == *"| Email: john@personal.com "*"|"* ]]
}
