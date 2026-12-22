#!/usr/bin/env bats
# ci_bats_pin.bats - CI installs the bats version that the Makefile and
# CONTRIBUTING.md name, without a lookup of the latest release (issue #261).

load test_helper

@test "the CI hooks job installs the documented bats version without a release lookup (#261)" {
  local workflow="$PROJECT_ROOT/.github/workflows/ci.yml" pin hooks_job clones
  pin="$(awk '$1 == "BATS_VERSION" { print $3 }' "$PROJECT_ROOT/Makefile")"
  [ -n "$pin" ]
  hooks_job="$(awk '/^  [a-z].*:$/ { job = $1 } job == "hooks:"' "$workflow")"

  # bats-action downloads from api.github.com even when its version is set.
  [[ "$hooks_job" != *"bats-core/bats-action"* ]]
  [[ "$hooks_job" == *"git clone --branch v$pin --depth 1 https://github.com/bats-core/bats-core.git"* ]]
  [[ "$hooks_job" == *'"$RUNNER_TEMP/bats-core/install.sh" /usr/local'* ]]

  # Every other clone names the same version; one without --branch fails too.
  clones="$(grep -h 'git clone .*/bats-core\.git' "$workflow" "$PROJECT_ROOT/CONTRIBUTING.md")"
  run grep -vF -- "--branch v$pin " <<< "$clones"
  [ "$status" -eq 1 ]
}
