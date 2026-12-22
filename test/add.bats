#!/usr/bin/env bats

load test_helper

# cmd_add runs the interactive prompt_account_info wizard and then calls
# cmd_apply, so tests feed stdin and pre-create key files where a real
# ssh-keygen pause would otherwise be required.
setup_add_command() {
  source "$PROJECT_ROOT/lib/commands/add.sh"
  source "$PROJECT_ROOT/lib/commands/apply.sh"
}

@test "add fails when git-auto-switch is not initialized" {
  setup_add_command

  run cmd_add <<< ""
  [ "$status" -ne 0 ]
  [[ "$output" == *"error: Not initialized"* ]]
  [[ "$output" == *"hint: run 'gas init' first"* ]]
}

@test "add aborts cleanly when the account wizard is aborted" {
  create_test_state
  save_state
  setup_add_command

  # 'personal' already exists, so the wizard hits the fix-it menu; 'a' aborts.
  local input
  input=$(printf '%s\n' "personal" "" "" "" "" "Dup User" "dup@example.com" "a")
  run cmd_add <<< "$input"
  [ "$status" -eq 0 ]
  [[ "$output" == *"cancelled"* ]]

  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 1 ]
}

@test "add wizard creates the account and applies configuration" {
  create_test_state
  save_state
  setup_add_command

  # Pre-create the existing account's key so cmd_apply only pauses once
  # (for the freshly generated key of the new account).
  touch "$HOME/.ssh/id_personal"

  local input
  input=$(printf '%s\n' "second" "" "" "" "" "Second User" "second@example.com" "" "n")
  run cmd_add <<< "$input"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nAdd New Account\n  The account is saved'* ]]
  [[ "$output" == *"added successfully"* ]]
  [[ "$output" != *"===="* ]]

  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 2 ]
  [ "$(jq -r '.accounts[1].id' "$CONFIG_FILE")" = "second" ]
  [ "$(jq -r '.accounts[1].git_email' "$CONFIG_FILE")" = "second@example.com" ]

  # cmd_apply ran: SSH host alias, per-account gitconfig and the hook exist.
  grep -q "^Host gh-second" "$SSH_CONFIG"
  [ -f "$HOME/.gitconfig-second" ]
  [ -x "$HOOKS_DIR/pre-commit" ]
}

assert_add_help_exits() {
  run assert_completes_within 10 run_gas add --help
  [ "$status" -eq 0 ]
  run_gas add --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas add"* ]]
  [[ "$output" != *"Add New Account"* ]]
}

@test "add --help prints usage before init, without starting the wizard (issue #214)" {
  assert_add_help_exits
  [ ! -e "$CONFIG_FILE" ]
}

@test "add --help prints usage after init, without starting the wizard (issue #214)" {
  create_test_state
  save_state
  cp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"

  assert_add_help_exits
  cmp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"
}

@test "add rejects unknown flags and arguments (issue #214)" {
  run_gas add --bogus
  assert_usage_error add "Unknown option for 'add': --bogus"
  run_gas add extra
  assert_usage_error add "Unexpected extra argument for 'add': extra"
}

@test "add draws its header as a box on a terminal (issue #220)" {
  create_test_state
  save_state
  setup_add_command

  local input
  input=$(printf '%s\n' "personal" "" "" "" "" "Dup User" "dup@example.com" "a")
  # The probe style_init caches when stdout is a terminal.
  GAS_TTY_1=true NO_COLOR=1 TERM=xterm LC_ALL=C COLUMNS=80 run cmd_add <<< "$input"
  [ "$status" -eq 0 ]
  [[ "$output" == *"+-[Add New Account]-"* ]]
  [[ "$output" == *"| The account is saved and applied "*"|"* ]]
  [[ "$output" != *"===="* ]]
}
