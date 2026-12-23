#!/usr/bin/env bats
# coverage_kcov.bats — issue #163 regression: with kcov installed, make
# coverage must tolerate the documented kcov PS4/BASH_SOURCE set -u tracing
# artifacts and still report the bash coverage percentage, while failing
# closed on anything unknown. The Makefile's kcov branch delegates to
# scripts/kcov-bats-coverage.sh; these tests drive that script with a stub
# kcov on PATH that mimics the documented artifact conditions (canned TAP
# stream, coverage.json written, exit 1 — what real kcov does when the
# traced suite has failures). The allowlist is keyed on test file + test
# name, never on line number: bats reports the failing assertion's line,
# which drifts as test bodies edit, so the canned diagnostics below
# deliberately carry line numbers that match no @test declaration. The CI
# coverage job runs the same script (issue #274).

load test_helper

# Stub kcov: emits the canned TAP stream ($STUB_TAP_FILE when set, else the
# built-in artifacts-only stream), writes coverage.json into the outdir ($2,
# after --include-path=...) unless STUB_NO_COVERAGE_JSON=1, and exits
# $STUB_KCOV_RC (default 1).
setup_kcov_stub() {
  STUB_BIN="$TEST_TEMP_DIR/kcovstub"
  mkdir -p "$STUB_BIN"
  cat > "$STUB_BIN/kcov" <<'STUBEOF'
#!/usr/bin/env bash
outdir="$2"
mkdir -p "$outdir"
if [ "${STUB_NO_COVERAGE_JSON:-0}" != "1" ]; then
  if [ -n "${STUB_COVERAGE_JSON:-}" ]; then
    printf '%s\n' "$STUB_COVERAGE_JSON" > "$outdir/coverage.json"
  else
    printf '%s\n' '{"percent_covered": 78.27, "covered_lines": 1255, "total_lines": 1603}' > "$outdir/coverage.json"
  fi
fi
if [ "${STUB_SPLIT_OK:-0}" = "1" ]; then
  printf '1..2\nok 1 bootstraps without a config\no'
  printf 'leftover trace text ]]\n' >&2
  printf 'k 2 lists accounts\n'
elif [ -n "${STUB_TAP_FILE:-}" ]; then
  cat "$STUB_TAP_FILE"
else
  cat <<'TAP'
1..6
ok 1 bootstraps without a config
not ok 2 apply <id> with a stale managed block survives set -u with GAS_REMOVED_* unset (U1)
# (in test file test/apply.bats, line 801)
ok 3 lists accounts
not ok 4 remove_managed_* initialize their collectors with the set -u :- guard (U1, Bash 3.2 safe)
# (in test file test/apply.bats, line 876)
not ok 5 find_git_repos tolerates an unreadable subdirectory under errexit (F-BUG-007, issue #103)
# (in test file test/remotes.bats, line 380)
not ok 6 applicators read the flag globals set -u safe when the globals are unset (issue #110)
# (in test file test/applicators.bats, line 603)
TAP
fi
exit "${STUB_KCOV_RC:-1}"
STUBEOF
  chmod +x "$STUB_BIN/kcov"
}

# The coverage target's kcov then-branch — from the recipe's 'if command -v
# kcov' line through its 'else', so the assertions read those exact lines
# and not the target's other echoes.
coverage_kcov_branch() {
  awk '
    /^coverage:/ { intarget=1 }
    intarget && /^[[:space:]@]*if command -v kcov/ { inbranch=1 }
    inbranch { print }
    inbranch && /^[[:space:]]*else[[:space:]]/ { exit }
  ' "$PROJECT_ROOT/Makefile"
}

@test "coverage target kcov branch delegates to scripts/kcov-bats-coverage.sh (issue #163)" {
  run coverage_kcov_branch
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [[ "$output" == *"scripts/kcov-bats-coverage.sh"* ]]
  run grep -F 'kcov --include-path' <<<"$output"
  [ "$status" -ne 0 ]
}

@test "kcov-bats-coverage exits 0 and reports the percentage when only allowlisted artifacts fail (issue #163)" {
  setup_kcov_stub
  run env PATH="$STUB_BIN:$PATH" bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 0 ]
  [[ "$output" == *"78.27%"* ]]
  [[ "$output" == *"1255/1603"* ]]
  [[ "$output" == *"4 allowlisted"* ]]
}

@test "kcov-bats-coverage exits 0 with the percentage when the suite is fully green under kcov (issue #163)" {
  setup_kcov_stub
  cat > "$TEST_TEMP_DIR/tap.txt" <<'TAP'
1..2
ok 1 bootstraps without a config
ok 2 lists accounts
TAP
  run env PATH="$STUB_BIN:$PATH" STUB_TAP_FILE="$TEST_TEMP_DIR/tap.txt" STUB_KCOV_RC=0 \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 0 ]
  [[ "$output" == *"78.27%"* ]]
  [[ "$output" == *"0 allowlisted"* ]]
}

@test "kcov-bats-coverage exits 1 on a non-allowlisted failure (issue #163)" {
  setup_kcov_stub
  cat > "$TEST_TEMP_DIR/tap.txt" <<'TAP'
1..2
ok 1 bootstraps without a config
not ok 2 a real regression appeared
# (in test file test/apply.bats, line 100)
TAP
  run env PATH="$STUB_BIN:$PATH" STUB_TAP_FILE="$TEST_TEMP_DIR/tap.txt" \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"non-allowlisted failure: a real regression appeared"* ]]
}

@test "kcov-bats-coverage keys the allowlist on file + name, so the same name in another file fails closed (issue #163)" {
  setup_kcov_stub
  cat > "$TEST_TEMP_DIR/tap.txt" <<'TAP'
1..2
ok 1 bootstraps without a config
not ok 2 find_git_repos tolerates an unreadable subdirectory under errexit (F-BUG-007, issue #103)
# (in test file test/other.bats, line 10)
TAP
  run env PATH="$STUB_BIN:$PATH" STUB_TAP_FILE="$TEST_TEMP_DIR/tap.txt" \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"non-allowlisted failure"* ]]
}

@test "kcov-bats-coverage exits 1 when a failure lacks its diagnostic line (issue #163)" {
  setup_kcov_stub
  cat > "$TEST_TEMP_DIR/tap.txt" <<'TAP'
1..2
not ok 1 a failing test
ok 2 another test
TAP
  run env PATH="$STUB_BIN:$PATH" STUB_TAP_FILE="$TEST_TEMP_DIR/tap.txt" \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"missing or malformed diagnostic line after: a failing test"* ]]
}

@test "kcov-bats-coverage exits 1 when the TAP plan line is missing (issue #163)" {
  setup_kcov_stub
  cat > "$TEST_TEMP_DIR/tap.txt" <<'TAP'
ok 1 bootstraps without a config
TAP
  run env PATH="$STUB_BIN:$PATH" STUB_TAP_FILE="$TEST_TEMP_DIR/tap.txt" \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no bats TAP plan line"* ]]
}

@test "kcov-bats-coverage exits 1 on a TAP result-count mismatch (truncated suite) (issue #163)" {
  setup_kcov_stub
  cat > "$TEST_TEMP_DIR/tap.txt" <<'TAP'
1..3
ok 1 bootstraps without a config
ok 2 lists accounts
TAP
  run env PATH="$STUB_BIN:$PATH" STUB_TAP_FILE="$TEST_TEMP_DIR/tap.txt" \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"TAP result count 2 != plan 3"* ]]
}

@test "kcov-bats-coverage exits 1 on the bats Executed-count warning (issue #163)" {
  setup_kcov_stub
  cat > "$TEST_TEMP_DIR/tap.txt" <<'TAP'
1..2
ok 1 bootstraps without a config
# bats warning: Executed 2 instead of expected 3
ok 2 lists accounts
TAP
  run env PATH="$STUB_BIN:$PATH" STUB_TAP_FILE="$TEST_TEMP_DIR/tap.txt" \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bats warning line present"* ]]
}

@test "kcov-bats-coverage exits 1 when kcov produced no coverage.json (issue #163)" {
  setup_kcov_stub
  run env PATH="$STUB_BIN:$PATH" STUB_NO_COVERAGE_JSON=1 \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no coverage.json"* ]]
}

@test "kcov-bats-coverage exits 1 when coverage.json reports total_lines=0 (issue #163)" {
  setup_kcov_stub
  run env PATH="$STUB_BIN:$PATH" \
    STUB_COVERAGE_JSON='{"percent_covered": 0, "covered_lines": 0, "total_lines": 0}' \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"total_lines=0"* ]]
}

@test "kcov-bats-coverage exits 1 with an actionable message when kcov is missing from PATH (issue #163)" {
  local minbin="$TEST_TEMP_DIR/minbin"
  mkdir -p "$minbin"
  ln -s "$(command -v bash)" "$minbin/bash"
  run env PATH="$minbin" bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 1 ]
  [[ "$output" == *"kcov not found"* ]]
}

@test "kcov-bats-coverage refuses an outdir with dot components (issue #163)" {
  run bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "../escape"
  [ "$status" -eq 2 ]
  [[ "$output" == *"dot components"* ]]
}

@test "CI coverage job runs scripts/kcov-bats-coverage.sh and no kcov suite of its own (issue #274)" {
  local workflow="$PROJECT_ROOT/.github/workflows/ci.yml"
  run grep -E '^ +run: bash scripts/kcov-bats-coverage\.sh coverage/kcov "\$GITHUB_STEP_SUMMARY"$' "$workflow"
  [ "$status" -eq 0 ]
  run grep -F 'kcov --include-path' "$workflow"
  [ "$status" -eq 1 ]
}

@test "kcov-bats-coverage exits 0 when trace text on stderr splits an ok line (issue #274)" {
  setup_kcov_stub
  run env PATH="$STUB_BIN:$PATH" STUB_SPLIT_OK=1 STUB_KCOV_RC=0 \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out"
  [ "$status" -eq 0 ]
  [[ "$output" == *"leftover trace text"* ]]
  [[ "$output" == *"0 allowlisted"* ]]
}

@test "kcov-bats-coverage appends the figures and the known artifacts to the summary file (issue #274)" {
  setup_kcov_stub
  echo "earlier step" > "$TEST_TEMP_DIR/summary.md"
  run env PATH="$STUB_BIN:$PATH" bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out" "$TEST_TEMP_DIR/summary.md"
  [ "$status" -eq 0 ]
  run cat "$TEST_TEMP_DIR/summary.md"
  [ "${lines[0]}" = "earlier step" ]
  [[ "$output" == *"**78.27%** bash line coverage (1255/1603 lines"* ]]
  [[ "$output" == *"4 test failure(s) tolerated"* ]]
  [[ "$output" == *"  - test/applicators.bats - \`applicators read the flag globals"* ]]
}

@test "kcov-bats-coverage writes no summary when a failure is not allowlisted (issue #274)" {
  setup_kcov_stub
  cat > "$TEST_TEMP_DIR/tap.txt" <<'TAP'
1..1
not ok 1 a real regression appeared
# (in test file test/apply.bats, line 100)
TAP
  run env PATH="$STUB_BIN:$PATH" STUB_TAP_FILE="$TEST_TEMP_DIR/tap.txt" \
    bash "$PROJECT_ROOT/scripts/kcov-bats-coverage.sh" "$TEST_TEMP_DIR/kcov-out" "$TEST_TEMP_DIR/summary.md"
  [ "$status" -eq 1 ]
  [ ! -e "$TEST_TEMP_DIR/summary.md" ]
}
