#!/usr/bin/env bats

load test_helper

ESC=$'\033'
TAB=$'\t'

setup_list_command() {
  source "$PROJECT_ROOT/lib/commands/list.sh"
}

# create_test_state's account and add_work_account's, as piped records.
create_records() {
  PERSONAL_RECORD="personal${TAB}Personal${TAB}John Doe${TAB}john@personal.com${TAB}gh-personal${TAB}$HOME/workspace/personal"
  WORK_RECORD="work${TAB}Work${TAB}John Work${TAB}john@work.com${TAB}gh-work${TAB}$HOME/workspace/work,$HOME/projects/company"
}

add_work_account() {
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work", "'"$HOME"'/projects/company"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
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

@test "list prints one tab-separated record with the account details" {
  create_records
  create_test_state
  save_state
  setup_list_command

  run cmd_list
  [ "$status" -eq 0 ]
  [[ "$output" == "$PERSONAL_RECORD" ]]
}

@test "list keeps full-CLI jq to one account projection per account (F-PERF-004)" {
  create_records
  create_test_state
  add_work_account
  save_state
  setup_jq_stub
  : > "$JQ_CALLS_LOG"

  run env PATH="$STUB_BIN:$PATH" JQ_CALLS_LOG="$JQ_CALLS_LOG" \
    bash "$PROJECT_ROOT/git-auto-switch" list

  [ "$status" -eq 0 ]
  [ "$output" = "$PERSONAL_RECORD"$'\n'"$WORK_RECORD" ]
  [ "$(jq_projection_count)" -eq 2 ]
  # Four fixed schema/count calls plus one projection for each account.
  [ "$(jq_call_count)" -eq 6 ]
}

@test "list prints every configured account" {
  create_records
  create_test_state
  add_work_account
  save_state
  setup_list_command

  run cmd_list
  [ "$status" -eq 0 ]
  [ "$output" = "$PERSONAL_RECORD"$'\n'"$WORK_RECORD" ]
}

@test "list --help prints usage instead of the accounts (issue #214)" {
  create_test_state
  save_state

  run_gas list --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas list"* ]]
  [[ "$output" == *"--json"* ]]
  [[ "$output" != *"john@personal.com"* ]]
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

# --- output modes (issue #216) ----------------------------------------------

@test "list draws a boxed table on a styled stdout (issue #216)" {
  create_test_state
  add_work_account
  save_state

  # Wide enough for the long temporary paths of macOS.
  LC_ALL=C.UTF-8 COLUMNS=400 FORCE_COLOR=1 run_gas list
  [ "$status" -eq 0 ]
  [[ "$output" == *"$ESC["* ]]
  local plain
  plain="$(sed "s/$ESC\[[0-9;]*m//g" <<< "$output")"
  [[ "${plain%%$'\n'*}" == "╭─┐accounts┌─"*"╮" ]]
  grep -Eq '^│ id +name +email +ssh alias +workspaces +git name +│$' <<< "$plain"
  grep -Eq "^│ work +Work +john@work.com +gh-work +$HOME/workspace/work, $HOME/projects/company +John Work +│\$" <<< "$plain"
  grep -Eq '^│ 2 accounts · 3 workspaces +│$' <<< "$plain"
}

@test "list hides the git name, then the workspaces, on a narrower box (issue #216)" {
  create_test_state
  save_state

  LC_ALL=C.UTF-8 COLUMNS=60 FORCE_COLOR=1 run_gas list
  [ "$status" -eq 0 ]
  [[ "$output" == *"hidden: workspaces, git name · all fields: --json"* ]]
  [[ "$output" == *"john@personal.com"* ]]
  [[ "$output" == *"1 account · 1 workspace"* ]]
}

@test "list keeps the box without color on a NO_COLOR terminal (issue #216)" {
  create_test_state
  save_state
  setup_list_command

  # The probe style_init caches when stdout is a terminal.
  GAS_TTY_1=true NO_COLOR=1 TERM=xterm LC_ALL=C run cmd_list
  [ "$status" -eq 0 ]
  [[ "$output" == "+-[accounts]-"* ]]
  [[ "$output" != *"$ESC"* ]]

  # Neither a dumb terminal nor a pipe gets the box.
  create_records
  GAS_TTY_1=true TERM=dumb run cmd_list
  [ "$output" = "$PERSONAL_RECORD" ]
  NO_COLOR=1 FORCE_COLOR=1 run_gas list
  [ "$output" = "$PERSONAL_RECORD" ]
}

@test "list piped output does not depend on the width (issue #216)" {
  create_test_state
  add_work_account
  save_state
  create_records

  local narrow
  COLUMNS=40 run_gas list
  [ "$status" -eq 0 ]
  narrow="$output"
  COLUMNS=200 run_gas list
  [ "$status" -eq 0 ]
  [ "$output" = "$narrow" ]
  [ "$output" = "$PERSONAL_RECORD"$'\n'"$WORK_RECORD" ]
}

@test "list --json prints every field and no ESC byte (issue #216)" {
  create_test_state
  add_work_account
  # A hostile name, and an account without the optional fields.
  STATE_JSON="$(jq --arg name "Wo${ESC}[31mrk \"日\"" \
    '.accounts[1].name = $name | .accounts[0] |= del(.git_name, .ssh_key_path)' <<< "$STATE_JSON")"
  save_state

  FORCE_COLOR=1 run_gas list --json
  [ "$status" -eq 0 ]
  [[ "$output" != *"$ESC"* ]]
  jq -e --arg home "$HOME" --arg name "Wo${ESC}[31mrk \"日\"" '. == {accounts: [
    {id: "personal", name: "Personal", git_name: "", git_email: "john@personal.com",
     ssh_alias: "gh-personal", ssh_key_path: "", workspaces: ["\($home)/workspace/personal"]},
    {id: "work", name: $name, git_name: "John Work", git_email: "john@work.com",
     ssh_alias: "gh-work", ssh_key_path: "\($home)/.ssh/id_work",
     workspaces: ["\($home)/workspace/work", "\($home)/projects/company"]}
  ]}' <<< "$output"
}

@test "list --json has no color on a terminal, where jq adds its own (issue #216)" {
  create_test_state
  save_state

  : > "$TEST_TEMP_DIR/no-input"
  run run_pty "$TEST_TEMP_DIR/no-input" env TERM=xterm \
    bash "$PROJECT_ROOT/git-auto-switch" list --json
  [ "$status" -ne 127 ] || skip "no PTY driver"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"id": "personal"'* ]]
  [[ "$output" != *"$ESC"* ]]
}

@test "list without accounts keeps stdout empty, or an empty JSON list (issue #216)" {
  init_state
  save_state

  run_gas list
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == *"No accounts configured"* ]]
  [[ "$stderr" == *"hint: run 'gas add'"* ]]

  run_gas list --json
  [ "$status" -eq 0 ]
  jq -e '. == {accounts: []}' <<< "$output"
}

@test "list loads a verbatim copy of the README configuration sample (issue #250)" {
  awk '/Configuration file format/ { section = 1 }
    section && sample && /^```$/ { exit }
    sample { print }
    section && /^```json$/ { sample = 1 }' \
    "$PROJECT_ROOT/README.md" > "$HOME/.git-auto-switch/config.json"

  run_gas list
  [ "$status" -eq 0 ]
  [[ "$output" == "work${TAB}Work Account${TAB}John Doe${TAB}john@company.com${TAB}gh-work${TAB}"* ]]
}
