#!/usr/bin/env bats

load test_helper

# Test current command helper — delegates to the production lookup so the
# tests exercise the real canonicalizer instead of a copy of it.
test_find_account_for_directory() {
  local dir="$1"
  find_account_by_workspace "$dir"
}

@test "current finds account for directory inside workspace" {
  create_test_state
  mkdir -p "$HOME/workspace/personal/project1"

  local account
  account=$(test_find_account_for_directory "$HOME/workspace/personal/project1")

  [ -n "$account" ]
  [ "$(echo "$account" | jq -r '.id')" = "personal" ]
}

@test "current returns empty for directory outside workspace" {
  create_test_state
  mkdir -p "$HOME/other/project"

  local account
  account=$(test_find_account_for_directory "$HOME/other/project")

  [ -z "$account" ] || [ "$account" = "null" ]
}

@test "current finds correct account with multiple accounts" {
  create_test_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"

  mkdir -p "$HOME/workspace/personal/myproject"
  mkdir -p "$HOME/workspace/work/company"

  # Check personal workspace
  local account1
  account1=$(test_find_account_for_directory "$HOME/workspace/personal/myproject")
  [ "$(echo "$account1" | jq -r '.id')" = "personal" ]

  # Check work workspace
  local account2
  account2=$(test_find_account_for_directory "$HOME/workspace/work/company")
  [ "$(echo "$account2" | jq -r '.id')" = "work" ]
}

@test "current finds account with multiple workspaces" {
  init_state
  add_account "$(account_json \
    --arg id "dev" --arg name "Developer" --arg ssh_alias "gh-dev" \
    --arg ssh_key_path "$HOME/.ssh/id_dev" \
    --argjson workspaces '["'"$HOME"'/workspace/main", "'"$HOME"'/projects"]' \
    --arg git_name "Dev User" --arg git_email "dev@example.com")"

  mkdir -p "$HOME/workspace/main/repo1"
  mkdir -p "$HOME/projects/repo2"

  # Check first workspace
  local account1
  account1=$(test_find_account_for_directory "$HOME/workspace/main/repo1")
  [ "$(echo "$account1" | jq -r '.id')" = "dev" ]

  # Check second workspace
  local account2
  account2=$(test_find_account_for_directory "$HOME/projects/repo2")
  [ "$(echo "$account2" | jq -r '.id')" = "dev" ]
}

@test "command functions stay under the 80-line ceiling (issue #112, AC1)" {
  # AC1 pins each of the four command functions at <= 80 lines after the
  # helper extraction. Measure from the definition line to the closing brace
  # (column 0), the same span the acceptance criterion names.
  local f fn lines
  for f in audit validate apply init; do
    fn="cmd_$f"
    lines=$(awk -v fn="$fn" '
      index($0, fn "() {") == 1 { start = NR }
      start && /^}/ { print NR - start + 1; exit }
    ' "$PROJECT_ROOT/lib/commands/$f.sh")
    [ -n "$lines" ]
    [ "$lines" -le 80 ]
  done
}
