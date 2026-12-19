#!/usr/bin/env bats
# negated_assertions.bats — issue #165: absence assertions must be able to
# fail a bats test mid-body.
#
# bash exempts `!`-inverted commands from errexit and the ERR trap, so a bare
# `! cmd` absence assertion only fails the test when it is the body's last
# command — mid-body it passes vacuously when the asserted-absent content is
# present. Every absence assertion in this suite therefore routes through
# `run` + a `[ "$status" -ne 0 ]` check (the idiom test/apply.bats documents).
# The tests below demonstrate the guarantee on a nested bats run: a mid-body
# absence assertion whose asserted-absent content is left in place fails the
# run, whatever command follows it.

load test_helper

@test "mid-body absence assertion fails when the asserted-absent content is present (issue #165)" {
  # The nested test leaves the asserted-absent content in place mid-body and
  # then runs a succeeding command — the exact shape that passed vacuously
  # under the old `! grep -q` idiom.
  local fixture="$TEST_TEMP_DIR/absence-present.bats"
  cat > "$fixture" <<'EOF'
@test "nested: mid-body absence assertion with content present" {
  echo "gh-old" > "$BATS_TEST_TMPDIR/ssh_config"
  run grep -q "gh-old" "$BATS_TEST_TMPDIR/ssh_config"
  [ "$status" -ne 0 ]
  true
}
EOF

  run bats "$fixture"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not ok"* ]]
}

@test "mid-body absence assertion passes when the asserted-absent content is absent (issue #165)" {
  local fixture="$TEST_TEMP_DIR/absence-absent.bats"
  cat > "$fixture" <<'EOF'
@test "nested: mid-body absence assertion with content absent" {
  echo "existing-host" > "$BATS_TEST_TMPDIR/ssh_config"
  run grep -q "gh-old" "$BATS_TEST_TMPDIR/ssh_config"
  [ "$status" -ne 0 ]
  true
}
EOF

  run bats "$fixture"
  [ "$status" -eq 0 ]
}
