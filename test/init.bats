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

@test "init stops with an error when its input ends in the first account (issue #226)" {
  # No answer, a rejected name, and every answer but the email.
  local input
  for input in '' 'bad name!\n' 'first\n\n\n\n\nFirst User\n'; do
    run_gas_input "$input" init
    [ "$status" -eq 1 ]
    [[ "$stderr" == *"error: Input ended before the first account was complete; nothing was saved"* ]]
    [[ "$stderr" == *"hint: run 'gas init' to start again"* ]]
    [ ! -e "$CONFIG_FILE" ]
  done
}

@test "init keeps only the finished accounts when its input ends later (issue #226)" {
  # At 'add another?', in the second account, and at 'apply now?'.
  local first='first\n\n\n\n\nFirst User\nfirst@example.com\n' rest
  for rest in '' 'y\n' 'y\nsecond\n\n\n\n\nSecond User\n' 'n\n'; do
    rm -f "$CONFIG_FILE"
    run_gas_input "$first$rest" init
    [ "$status" -eq 1 ]
    [[ "$stderr" == *"error: Input ended before setup was complete; the finished accounts are saved in $CONFIG_FILE"* ]]
    [[ "$stderr" == *"or 'gas apply' to apply the configuration"* ]]
    [ "$(jq -c '[.accounts[].id]' "$CONFIG_FILE")" = '["first"]' ]
    [ ! -e "$SSH_CONFIG" ]
  done
}

@test "init stops with an error when its input ends at the default account menu (issue #226)" {
  local input='one\n\n\n\n\nOne\none@example.com\ny\ntwo\n\n\n\n\nTwo\ntwo@example.com\nn\n' choice
  for choice in '' '9\n'; do
    rm -f "$CONFIG_FILE"
    run_gas_input "$input$choice" init
    [ "$status" -eq 1 ]
    [[ "$stderr" == *"error: Input ended before setup was complete"* ]]
    [ "$(jq -c '[.accounts[].id]' "$CONFIG_FILE")" = '["one","two"]' ]
    run git config --global --get user.email
    [ -z "$output" ]
  done
}

@test "init leaves an existing configuration unchanged when its input ends (issue #226)" {
  create_test_state
  save_state
  cp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"

  local input
  for input in '' 'y\n' 'y\nfirst\n'; do
    run_gas_input "$input" init
    [ "$status" -eq 1 ]
    [[ "$stderr" == *"error: Input ended before"* ]]
    cmp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"
  done
}

@test "init asks again for a relative workspace (issue #267)" {
  run_gas_input "first\nclients\n~/clients\n\n\n\nJane\njane@example.com\nn\nn\n" init
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Workspace 'clients' is not an absolute path"* ]]
  [ "$(jq -c '.accounts[0].workspaces' "$CONFIG_FILE")" = '["~/clients"]' ]
}
