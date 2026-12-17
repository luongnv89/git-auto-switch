#!/usr/bin/env bats
# precommit_pins.bats — scripts/check-pre-commit-pins.sh (plan task 2.3 guard)

load test_helper

@test "check-pre-commit-pins passes on the repo's real .pre-commit-config.yaml" {
  run bash "$PROJECT_ROOT/scripts/check-pre-commit-pins.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"all 6 hook revs"* ]]
  [[ "$output" == *"40-hex SHAs"* ]]
}

@test "check-pre-commit-pins rejects a floating tag rev" {
  local bad="$TEST_TEMP_DIR/bad-config.yaml"
  cat > "$bad" <<'YAML'
repos:
  - repo: https://github.com/pre-commit/pre-commit-hooks
    rev: v5.0.0
    hooks:
      - id: trailing-whitespace
YAML
  run bash "$PROJECT_ROOT/scripts/check-pre-commit-pins.sh" "$bad"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not a pinned 40-hex SHA"* ]]
}

@test "check-pre-commit-pins rejects a short SHA rev" {
  local bad="$TEST_TEMP_DIR/short-config.yaml"
  cat > "$bad" <<'YAML'
repos:
  - repo: https://github.com/pre-commit/pre-commit-hooks
    rev: cef0300fd0fc  # v5.0.0
    hooks:
      - id: trailing-whitespace
YAML
  run bash "$PROJECT_ROOT/scripts/check-pre-commit-pins.sh" "$bad"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not a pinned 40-hex SHA"* ]]
}

@test "check-pre-commit-pins accepts a 40-hex rev with a trailing comment" {
  local good="$TEST_TEMP_DIR/good-config.yaml"
  cat > "$good" <<'YAML'
repos:
  - repo: https://github.com/pre-commit/pre-commit-hooks
    rev: cef0300fd0fc4d2a87a85fa2093c6b283ea36f4b  # v5.0.0
    hooks:
      - id: trailing-whitespace
YAML
  run bash "$PROJECT_ROOT/scripts/check-pre-commit-pins.sh" "$good"
  [ "$status" -eq 0 ]
  [[ "$output" == *"all 1 hook revs"* ]]
}
