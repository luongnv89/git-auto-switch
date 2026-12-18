#!/usr/bin/env bats
# nesting_check.bats — scripts/check-nesting.sh (issue #113, F-CLEAN-006
# guard): the awk indent counter that pins AC1's nesting limit on the two
# hotspot files, and the counter's own measurement rules.

load test_helper

@test "check-nesting passes on the two hotspot files at the issue's limit" {
  run bash "$PROJECT_ROOT/scripts/check-nesting.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"lib/state/state.sh"* ]]
  [[ "$output" == *"lib/commands/audit.sh"* ]]
  [[ "$output" == *"within the limit 3"* ]]
}

@test "check-nesting rejects a deeper file and honors the limit argument" {
  local deep="$TEST_TEMP_DIR/deep.sh"
  cat > "$deep" <<'FIXTURE'
f() {
  if true; then
    if true; then
      if true; then
        if true; then
          echo deep
        fi
      fi
    fi
  fi
}
FIXTURE
  run bash "$PROJECT_ROOT/scripts/check-nesting.sh" 3 "$deep"
  [ "$status" -eq 1 ]
  [[ "$output" == *"exceeds the limit 3"* ]]

  # The same file passes when the limit covers its measured level (5).
  run bash "$PROJECT_ROOT/scripts/check-nesting.sh" 5 "$deep"
  [ "$status" -eq 0 ]
  [[ "$output" == *"within the limit 5"* ]]
}

@test "check-nesting excludes embedded jq strings and heredocs" {
  local embedded="$TEST_TEMP_DIR/embedded.sh"
  cat > "$embedded" <<'FIXTURE'
f() {
  local q='
    deep data
      deeper data
  '
  cat <<DATA
        indented heredoc data
DATA
  echo ok
}
FIXTURE
  run bash "$PROJECT_ROOT/scripts/check-nesting.sh" 3 "$embedded"
  [ "$status" -eq 0 ]
  [[ "$output" == *"within the limit 3"* ]]
}

@test "check-nesting reports a missing file" {
  run bash "$PROJECT_ROOT/scripts/check-nesting.sh" 3 "$TEST_TEMP_DIR/absent.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no such file"* ]]
}
