#!/usr/bin/env bats

load test_helper

# cmd_init is an interactive wizard: every test feeds the full stdin script
# the prompts expect (name, workspace, extra workspace, ssh alias, key path,
# git name, git email, then the follow-up questions).
setup_init_command() {
  source "$PROJECT_ROOT/lib/commands/init.sh"
  source "$PROJECT_ROOT/lib/commands/apply.sh"
}

@test "init cancels when configuration already exists and user declines" {
  create_test_state
  save_state
  setup_init_command

  run cmd_init <<< "n"
  [ "$status" -eq 0 ]
  [[ "$output" == *"already exists"* ]]
  [[ "$output" == *"cancelled"* ]]

  # Existing config is left untouched.
  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 1 ]
  [ "$(jq -r '.accounts[0].id' "$CONFIG_FILE")" = "personal" ]
}

@test "init wizard creates the config file and first account" {
  setup_init_command

  local input
  input=$(printf '%s\n' "first" "" "" "" "" "First User" "first@example.com" "n" "n")
  run cmd_init <<< "$input"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Initialization complete"* ]]

  [ -f "$CONFIG_FILE" ]
  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 1 ]
  [ "$(jq -r '.accounts[0].id' "$CONFIG_FILE")" = "first" ]
  [ "$(jq -r '.accounts[0].ssh_alias' "$CONFIG_FILE")" = "gh-first" ]
  [ "$(jq -r '.accounts[0].git_email' "$CONFIG_FILE")" = "first@example.com" ]

  # The single account becomes the default global Git identity.
  [ "$(git config --global --get user.name)" = "First User" ]
  [ "$(git config --global --get user.email)" = "first@example.com" ]
}

@test "init wizard can add a second account and select the default" {
  setup_init_command

  local input
  input=$(printf '%s\n' \
    "one" "" "" "" "" "User One" "one@example.com" \
    "y" \
    "two" "" "" "" "" "User Two" "two@example.com" \
    "n" "2" "n")
  run cmd_init <<< "$input"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Initialization complete"* ]]

  [ "$(jq '.accounts | length' "$CONFIG_FILE")" -eq 2 ]
  [ "$(jq -r '.accounts[1].id' "$CONFIG_FILE")" = "two" ]

  # Account picked in the default-account menu drives the global identity.
  [ "$(git config --global --get user.email)" = "two@example.com" ]
}

@test "init --help prints usage without prompting or creating a config (issue #214)" {
  run_gas init --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas init"* ]]
  [[ "$output" != *"Initial Setup"* ]]
  [ ! -e "$CONFIG_FILE" ]

  create_test_state
  save_state
  run_gas init --help
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [[ "$output" != *"already exists"* ]]
}

@test "init rejects unknown flags and arguments (issue #214)" {
  run_gas init --bogus
  assert_usage_error init "Unknown option for 'init': --bogus"
  run_gas init extra
  assert_usage_error init "Unexpected extra argument for 'init': extra"
  [ ! -e "$CONFIG_FILE" ]
}

@test "init draws its header and quick reference as boxes on a terminal (issue #220)" {
  setup_init_command

  local input
  input=$(printf '%s\n' "first" "" "" "" "" "First User" "first@example.com" "n" "n")
  # The probe style_init caches when stdout is a terminal.
  GAS_TTY_1=true NO_COLOR=1 TERM=xterm LC_ALL=C COLUMNS=80 run cmd_init <<< "$input"
  [ "$status" -eq 0 ]
  [[ "$output" == *"+-[Git Auto Switch - Initial Setup]-"* ]]
  [[ "$output" == *"| Tip: Press Ctrl+C anytime to save progress and quit. "*"|"* ]]
  [[ "$output" == *"Initialization complete!"* ]]
  [[ "$output" == *"+-[Quick reference]-"* ]]
  [[ "$output" == *"| gas list      - Show all accounts "*"|"* ]]
  [[ "$output" == *"Config saved to:"* ]]
  [[ "$output" != *"===="* ]]
}

@test "init prints the same text without a frame or banner when piped (issue #220)" {
  setup_init_command

  local input
  input=$(printf '%s\n' "first" "" "" "" "" "First User" "first@example.com" "n" "n")
  run cmd_init <<< "$input"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\nGit Auto Switch - Initial Setup\n  This wizard'* ]]
  [[ "$output" == *$'\nQuick reference\n  gas list      - Show all accounts\n'* ]]
  [[ "$output" == *$'\n  Config saved to: '"$CONFIG_FILE"* ]]
  [[ "$output" != *"===="* ]]
}

@test "init without an account is an error with a hint (issue #220)" {
  # Stands in for a wizard the user aborts.
  source "$PROJECT_ROOT/lib/commands/init.sh"
  prompt_account_info() { return 1; }

  run --separate-stderr cmd_init <<< "n"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"error: At least one account is required."* ]]
  [[ "$stderr" == *"hint: run 'gas init' to start again"* ]]
}

@test "init interrupted by Ctrl+C says how to go on (issue #220)" {
  source "$PROJECT_ROOT/lib/commands/init.sh"

  init_state
  run --separate-stderr _init_cleanup
  [ "$status" -eq 130 ]
  [[ "$stderr" == *"No accounts were configured."*"hint: run 'gas init' to start again"* ]]

  create_test_state
  run --separate-stderr _init_cleanup
  [ "$status" -eq 130 ]
  [[ "$output" == *"Progress saved to: $CONFIG_FILE"* ]]
  [[ "$stderr" == *"hint: run 'gas add' to add more accounts, or 'gas apply' to apply the configuration"* ]]
}
