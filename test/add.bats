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

@test "add stops with an error when its input ends, and saves nothing (issue #226)" {
  create_test_state
  save_state
  cp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"

  # No answer, a rejected name, and every answer but the email.
  local input
  for input in '' 'bad name!\n' 'second\n\n\n\n\nSecond User\n'; do
    run_gas_input "$input" add
    [ "$status" -eq 1 ]
    [[ "$stderr" == *"error: Input ended before every question was answered; the account was not saved"* ]]
    [[ "$stderr" == *"hint: run 'gas add' to start again"* ]]
    cmp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"
  done
}

@test "add keeps the finished account when its input ends at the last question (issue #226)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal" "$HOME/.ssh/id_second"

  run_gas_input "second\n\n\n\n$HOME/.ssh/id_second\nSecond User\nsecond@example.com\n" add
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"error: Input ended before the last question was answered"* ]]
  [[ "$stderr" == *"hint: account 'second' is saved and applied"* ]]
  [ "$(jq -r '.accounts[1].id' "$CONFIG_FILE")" = "second" ]
}

@test "add refuses an id that is another account's SSH alias, and the reverse (issue #266)" {
  create_test_state
  save_state
  cp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"

  run_gas_input "gh-personal\n\n\n\n\nJane\njane@example.com\na\n" add
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"error: The id 'gh-personal' is already the SSH alias of account 'personal'"* ]]
  cmp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"

  run_gas_input "second\n\n\npersonal\n\nJane\njane@example.com\na\n" add
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"error: The SSH alias 'personal' is already the id of another account"* ]]
  cmp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"
}

@test "add saves the account once the fix menu ends the clash (issue #266)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal" "$HOME/.ssh/id_second"

  # An alias equal to the account's own id is no clash.
  run_gas_input "second\n\n\npersonal\n$HOME/.ssh/id_second\nJane\njane@example.com\n3\nsecond\nn\n" add
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts[1] | .id + " " + .ssh_alias' "$CONFIG_FILE")" = "second second" ]
}

@test "add_account refuses the same clashes without the wizard (issue #266)" {
  create_test_state
  local fields=(--arg name "X" --arg ssh_key_path "~/key" \
    --argjson workspaces '["~/x"]' --arg git_name "X" --arg git_email "x@example.com")

  run add_account "$(account_json --arg id "gh-personal" --arg ssh_alias "gh-x" "${fields[@]}")"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Cannot add account 'gh-personal': The id 'gh-personal' is already the SSH alias of account 'personal'"* ]]

  run add_account "$(account_json --arg id "x" --arg ssh_alias "personal" "${fields[@]}")"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Cannot add account 'x': The SSH alias 'personal' is already the id of another account"* ]]
}

@test "add refuses an SSH alias or a workspace that is already used, and saves nothing (issue #275)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  cp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"

  # <workspace answers>|<SSH alias>|<message>: the alias, a folder inside the
  # other account's, one that contains it, the same one, and two that overlap.
  local ws="$HOME/workspace/personal" answers alias message
  while IFS='|' read -r answers alias message; do
    run_gas_input "second\n$answers\n\n$alias\n\nJane\njane@example.com\na\n" add
    cmp "$CONFIG_FILE" "$TEST_TEMP_DIR/before.json"
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"error: $message"* ]]
  done <<EOF
~/clients|gh-personal|The SSH alias 'gh-personal' is already the SSH alias of account 'personal'
~/workspace/personal/sub||The workspace '~/workspace/personal/sub' overlaps the workspace '$ws' of account 'personal'
~/clients\n~/workspace||The workspace '~/workspace' overlaps the workspace '$ws' of account 'personal'
~/workspace/personal/||The workspace '~/workspace/personal/' overlaps the workspace '$ws' of account 'personal'
~/clients\n~/clients/acme||The workspaces '~/clients' and '~/clients/acme' of the new account overlap
EOF

  run_gas apply
  [ "$status" -eq 0 ]
}

@test "add saves the account once the fix menu ends an alias and a workspace clash (issue #275)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal" "$HOME/.ssh/id_second"

  # The new folder only starts with the same text as the other account's.
  run_gas_input "second\n~/workspace/personal\n\ngh-personal\n$HOME/.ssh/id_second\nJane\njane@example.com\n3\ngh-second\n2\na\n~/workspace/personal2\nr\n0\nd\nn\n" add
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"The SSH alias 'gh-personal' is already"*"The workspace '~/workspace/personal' overlaps"* ]]
  [ "$(jq -c '.accounts[1] | [.id, .ssh_alias, .workspaces]' "$CONFIG_FILE")" = '["second","gh-second",["~/workspace/personal2"]]' ]
}

@test "add saves the renamed account with the defaults of its new name (issue #280)" {
  create_test_state
  save_state
  mkdir -p "$HOME/workspace/other/.ssh"
  touch "$HOME/.ssh/id_personal" "$HOME/workspace/other/.ssh/id_ed25519"

  run_gas_input "personal\n\n\n\n\nJane\njane@example.com\n1\nother\nn\n" add
  [ "$status" -eq 0 ]
  [ "$(jq -r '.accounts[1] | [.id, .ssh_alias, .ssh_key_path, .workspaces[]] | join(" ")' "$CONFIG_FILE")" = \
    "other gh-other $HOME/workspace/other/.ssh/id_ed25519 $HOME/workspace/other" ]
}

@test "add_account refuses a used SSH alias or workspace without the wizard (issue #275)" {
  create_test_state
  local fields=(--arg id "x" --arg name "X" --arg ssh_key_path "~/key" \
    --arg git_name "X" --arg git_email "x@example.com")

  run add_account "$(account_json --arg ssh_alias "gh-personal" --argjson workspaces '["~/x"]' "${fields[@]}")"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Cannot add account 'x': The SSH alias 'gh-personal' is already the SSH alias of account 'personal'"* ]]

  run add_account "$(account_json --arg ssh_alias "gh-x" --argjson workspaces '["~/x", "~/workspace"]' "${fields[@]}")"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Cannot add account 'x': The workspace '~/workspace' overlaps the workspace '$HOME/workspace/personal' of account 'personal'"* ]]

  run add_account "$(account_json --arg ssh_alias "gh-x" --argjson workspaces '["~/x/y", "~/x"]' "${fields[@]}")"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Cannot add account 'x': The workspaces '~/x/y' and '~/x' of the new account overlap"* ]]
}

# Only add_account is called here: 'gas add' goes on to apply an account it
# accepts. The first issue #275 test covers the same check through 'gas add'.
@test "add_account refuses the workspace / next to any other workspace (issue #279)" {
  create_test_state
  local before="$STATE_JSON" ws
  local fields=(--arg ssh_key_path "~/key" --arg git_name "X" --arg git_email "x@example.com")

  run add_account "$(account_json --arg id "root" --arg name "Root" --arg ssh_alias "gh-root" --argjson workspaces '["/"]' "${fields[@]}")"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Cannot add account 'root': The workspace '/' overlaps the workspace '$HOME/workspace/personal' of account 'personal'"* ]]

  STATE_JSON=$(echo "$before" | jq '.accounts[0].workspaces = ["/"]')
  for ws in "/srv" "/home/x/deep/er" "~/x" "/"; do
    run add_account "$(account_json --arg id "x" --arg name "X" --arg ssh_alias "gh-x" --argjson workspaces "[\"$ws\"]" "${fields[@]}")"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Cannot add account 'x': The workspace '$ws' overlaps the workspace '/' of account 'personal'"* ]]
  done
}

@test "add asks again for a relative workspace and applies the corrected one (issue #267)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal" "$HOME/.ssh/id_second"

  run_gas_input "second\nclients\n~/clients\n\n\n$HOME/.ssh/id_second\nJane\njane@example.com\nn\n" add
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Workspace 'clients' is not an absolute path"* ]]
  [ "$(jq -c '.accounts[1].workspaces' "$CONFIG_FILE")" = '["~/clients"]' ]
  git init -q "$HOME/clients/repo"
  [ "$(git -C "$HOME/clients/repo" config user.email)" = "jane@example.com" ]
}
