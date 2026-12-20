#!/usr/bin/env bats
# coverage_hint.bats — issue #162 regression: the coverage target's kcov
# install hint must name a method that works on current Ubuntu releases or
# point to the documented source-build path (AC1). Ubuntu 24.04 (noble)
# carries no kcov apt package (COVERAGE.md Tools section), so the old
# unqualified 'sudo apt-get install kcov (Debian/Ubuntu)' hint could not work
# there; the hint now keeps the working methods (brew on macOS, apt where apt
# carries kcov) and points to COVERAGE.md's pinned source build for noble.

load test_helper

makefile() { printf '%s\n' "$PROJECT_ROOT/Makefile"; }

# The coverage target's kcov else-branch — the hint block make prints when
# kcov is missing: from the recipe's 'else' line through its 'fi', so the
# assertions read those exact lines and not the target's other echoes.
coverage_hint() {
  awk '
    /^coverage:/ { intarget=1 }
    intarget && /^[[:space:]]*else[[:space:]]/ { inhint=1 }
    inhint { print }
    inhint && /^[[:space:]]*fi[[:space:]]*$/ { exit }
  ' "$(makefile)"
}

@test "coverage hint omits the stale unqualified apt kcov install (issue #162)" {
  run coverage_hint
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  run grep -F 'sudo apt-get install kcov (Debian/Ubuntu)' <<<"$output"
  [ "$status" -ne 0 ]
}

@test "coverage hint points to the documented source-build path (issue #162)" {
  run coverage_hint
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  run grep -F 'COVERAGE.md' <<<"$output"
  [ "$status" -eq 0 ]
}

@test "coverage hint tells Ubuntu 24.04 users their apt carries no kcov (issue #162)" {
  run coverage_hint
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  run grep -F '24.04' <<<"$output"
  [ "$status" -eq 0 ]
}

@test "coverage hint still names the working install methods (issue #162)" {
  run coverage_hint
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  run grep -F 'brew install kcov' <<<"$output"
  [ "$status" -eq 0 ]
  run grep -F 'apt-get install kcov' <<<"$output"
  [ "$status" -eq 0 ]
}
