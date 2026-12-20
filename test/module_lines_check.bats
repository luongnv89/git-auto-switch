#!/usr/bin/env bats
# module_lines_check.bats — scripts/check-module-lines.sh (issue #175,
# F-CLEAN-004 guard): the awk line counter that pins AC1's 400-line module
# ceiling across the whole library tree with no whitelist, and the
# counter's own measurement rules.

load test_helper

@test "check-module-lines passes on the whole library tree at the issue's ceiling" {
  run bash "$PROJECT_ROOT/scripts/check-module-lines.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"lib/applicators/remotes.sh"* ]]
  [[ "$output" == *"lib/applicators/remotes_probe.sh"* ]]
  [[ "$output" == *"lib/state/state_query.sh"* ]]
  [[ "$output" == *"lib/applicators/ssh_keygen.sh"* ]]
  [[ "$output" == *"within the ceiling 400"* ]]
}

@test "check-module-lines rejects an oversized module and honors the ceiling argument" {
  local big="$TEST_TEMP_DIR/big.sh"
  # 401 lines: exactly one over the default ceiling.
  awk 'BEGIN{for (i = 0; i < 401; i++) print "# line " i}' > "$big"
  run bash "$PROJECT_ROOT/scripts/check-module-lines.sh" 400 "$big"
  [ "$status" -eq 1 ]
  [[ "$output" == *"exceeds the ceiling 400"* ]]

  # The same file passes when the ceiling covers its line count (401).
  run bash "$PROJECT_ROOT/scripts/check-module-lines.sh" 401 "$big"
  [ "$status" -eq 0 ]
  [[ "$output" == *"within the ceiling 401"* ]]
}

@test "check-module-lines reports a missing file" {
  run bash "$PROJECT_ROOT/scripts/check-module-lines.sh" 400 "$TEST_TEMP_DIR/absent.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no such file"* ]]
}
