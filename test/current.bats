#!/usr/bin/env bats

load test_helper

setup_current_command() {
  source "$PROJECT_ROOT/lib/commands/current.sh"
}

@test "current fails when git-auto-switch is not initialized" {
  setup_current_command

  run cmd_current
  [ "$status" -ne 0 ]
  [[ "$output" == *"Not initialized"* ]]
}

@test "current reports the account for a directory inside its workspace" {
  create_test_state
  save_state
  setup_current_command

  mkdir -p "$HOME/workspace/personal/project1"
  cd "$HOME/workspace/personal/project1"

  run cmd_current
  [ "$status" -eq 0 ]
  [[ "$output" == *"Current Account: Personal"* ]]
  [[ "$output" == *"Account ID:  personal"* ]]
  [[ "$output" == *"john@personal.com"* ]]
  [[ "$output" == *"gh-personal"* ]]
}

@test "current matches a repo nested below the workspace root" {
  create_test_state
  save_state
  setup_current_command

  mkdir -p "$HOME/workspace/personal/deep/nested/repo"
  cd "$HOME/workspace/personal/deep/nested/repo"

  run cmd_current
  [ "$status" -eq 0 ]
  [[ "$output" == *"Current Account: Personal"* ]]
}

@test "current warns when the directory is outside every workspace" {
  create_test_state
  save_state
  setup_current_command

  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"

  run cmd_current
  [ "$status" -eq 1 ]
  [[ "$output" == *"No account configured for this directory"* ]]
  [[ "$output" == *"Global Git identity"* ]]
}

@test "current flags a repo whose git email differs from the account" {
  create_test_state
  save_state
  setup_current_command

  local repo="$HOME/workspace/personal/project1"
  mkdir -p "$repo"
  cd "$repo"
  git init -q
  git config user.name "Wrong User"
  git config user.email "wrong@example.com"

  run cmd_current
  [ "$status" -eq 0 ]
  [[ "$output" == *"Current Account: Personal"* ]]
  [[ "$output" == *"email mismatch"* ]]
  [[ "$output" == *"gas audit --fix"* ]]
}

@test "current keeps full-CLI jq to one account projection per account (F-PERF-004)" {
  create_test_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
  save_state
  mkdir -p "$HOME/workspace/personal/project1"
  cd "$HOME/workspace/personal/project1"
  setup_jq_stub
  : > "$JQ_CALLS_LOG"

  run env PATH="$STUB_BIN:$PATH" JQ_CALLS_LOG="$JQ_CALLS_LOG" \
    bash "$PROJECT_ROOT/git-auto-switch" current

  [ "$status" -eq 0 ]
  [[ "$output" == *"Current Account: Personal"* ]]
  [[ "$output" == *"Account ID:  personal"* ]]
  [ "$(jq_projection_count)" -eq 2 ]
  # Three fixed load calls and one workspace lookup, plus two projections.
  [ "$(jq_call_count)" -eq 6 ]
}

@test "current flags an origin that bypasses the SSH alias" {
  create_test_state
  save_state
  setup_current_command

  local repo="$HOME/workspace/personal/project1"
  mkdir -p "$repo"
  cd "$repo"
  git init -q
  git config user.email "john@personal.com"
  git remote add origin "git@github.com:user/repo.git"

  run cmd_current
  [ "$status" -eq 0 ]
  [[ "$output" == *"github.com instead of SSH alias"* ]]
}

@test "current matches the SSH alias as the exact remote host (issue #214)" {
  create_test_state
  save_state
  setup_current_command

  local repo="$HOME/workspace/personal/project1" url
  mkdir -p "$repo"
  cd "$repo"
  git init -q
  git config user.email "john@personal.com"
  git remote add origin "git@github.com:o/r.git"

  # The alias only appears in the path: still a github.com remote.
  for url in "git@github.com:o/gh-personal-tools.git" \
    "ssh://git@github.com/o/gh-personal-tools.git" \
    "https://github.com/o/gh-personal-tools.git"; do
    git remote set-url origin "$url"
    run cmd_current
    [ "$status" -eq 0 ]
    [[ "$output" == *"github.com instead of SSH alias"* ]]
    [[ "$output" == *"Actual URL:    $url"* ]]
  done

  # The alias is the host: github.com in the path is not a mismatch.
  for url in "git@gh-personal:o/github.com-tools.git" \
    "ssh://git@gh-personal/o/github.com-tools.git"; do
    git remote set-url origin "$url"
    run cmd_current
    [ "$status" -eq 0 ]
    [[ "$output" == *"Current Account: Personal"* ]]
    [[ "$output" != *"instead of SSH alias"* ]]
  done
}

@test "current --help prints usage outside every workspace (issue #214)" {
  create_test_state
  save_state
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"

  run_gas current --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas current"* ]]
  [[ "$output" != *"Global Git identity"* ]]
}

@test "current rejects unknown flags and arguments (issue #214)" {
  run_gas current --bogus
  assert_usage_error current "Unknown option for 'current': --bogus"
  run_gas current extra
  assert_usage_error current "Unexpected extra argument for 'current': extra"
}
