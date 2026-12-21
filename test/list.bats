#!/usr/bin/env bats

load test_helper

setup_list_command() {
  source "$PROJECT_ROOT/lib/commands/list.sh"
}

@test "list fails when git-auto-switch is not initialized" {
  setup_list_command

  run cmd_list
  [ "$status" -ne 0 ]
  [[ "$output" == *"Not initialized"* ]]
}

@test "list reports when no accounts are configured" {
  init_state
  save_state
  setup_list_command

  run cmd_list
  [ "$status" -eq 0 ]
  [[ "$output" == *"No accounts configured"* ]]
  [[ "$output" == *"add"* ]]
}

@test "list prints account details" {
  create_test_state
  save_state
  setup_list_command

  run cmd_list
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configured accounts (1)"* ]]
  [[ "$output" == *"[personal] Personal"* ]]
  [[ "$output" == *"John Doe <john@personal.com>"* ]]
  [[ "$output" == *"gh-personal"* ]]
  [[ "$output" == *"$HOME/workspace/personal"* ]]
}

@test "list keeps full-CLI jq to one account projection per account (F-PERF-004)" {
  create_test_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
  save_state
  setup_jq_stub
  : > "$JQ_CALLS_LOG"

  run env PATH="$STUB_BIN:$PATH" JQ_CALLS_LOG="$JQ_CALLS_LOG" \
    bash "$PROJECT_ROOT/git-auto-switch" list

  [ "$status" -eq 0 ]
  [[ "$output" == *"[personal] Personal"* ]]
  [[ "$output" == *"[work] Work"* ]]
  [ "$(jq_projection_count)" -eq 2 ]
  # Four fixed schema/count calls plus one projection for each account.
  [ "$(jq_call_count)" -eq 6 ]
}

@test "list prints every configured account" {
  create_test_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
  save_state
  setup_list_command

  run cmd_list
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configured accounts (2)"* ]]
  [[ "$output" == *"[personal] Personal"* ]]
  [[ "$output" == *"[work] Work"* ]]
  [[ "$output" == *"john@work.com"* ]]
}

@test "list --help prints usage instead of the accounts (issue #214)" {
  create_test_state
  save_state

  run_gas list --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas list"* ]]
  [[ "$output" != *"Configured accounts"* ]]
}

@test "list rejects unknown flags and arguments on stderr (issue #214)" {
  create_test_state
  save_state

  run_gas list --bogus
  assert_usage_error list "Unknown option for 'list': --bogus"
  run_gas list extra
  assert_usage_error list "Unexpected extra argument for 'list': extra"
  # A global flag is valid only before the command.
  run_gas list --no-color
  assert_usage_error list "Unknown option for 'list': --no-color"
}
