#!/usr/bin/env bats

# PR-body convention surface (issues #83 and #84): .github/PULL_REQUEST_TEMPLATE.md
# and CONTRIBUTING.md must both carry the Decision Record convention with the
# five stable labels, and both must require a Reproduction line on bug PRs.

load test_helper

template() { printf '%s\n' "$PROJECT_ROOT/.github/PULL_REQUEST_TEMPLATE.md"; }
contributing() { printf '%s\n' "$PROJECT_ROOT/CONTRIBUTING.md"; }

@test "PR template links the issue with a Closes line" {
  run grep -E '^[Cc]loses #[<]?[Ii]ssue' "$(template)"
  [ "$status" -eq 0 ]
}

@test "PR template has a Decision Record section with the five stable labels" {
  run grep -F '## Decision Record' "$(template)"
  [ "$status" -eq 0 ]
  for label in 'Root cause' 'Options considered' 'Options rejected' 'Selected option' 'Residual risk'; do
    run grep -F -- "- **$label:**" "$(template)"
    [ "$status" -eq 0 ] || echo "missing label: $label"
  done
}

@test "PR template requires a Reproduction line when the linked issue is a bug" {
  run grep -F -- '- **Reproduction:**' "$(template)"
  [ "$status" -eq 0 ]
  run grep -i 'bug' "$(template)"
  [ "$status" -eq 0 ]
  run grep -i 'regression test or reproduction command' "$(template)"
  [ "$status" -eq 0 ]
}

@test "CONTRIBUTING.md documents the Decision Record with the five stable labels" {
  run grep -F '## Decision Record' "$(contributing)"
  [ "$status" -eq 0 ]
  for label in 'Root cause' 'Options considered' 'Options rejected' 'Selected option' 'Residual risk'; do
    run grep -F -- "**$label**" "$(contributing)"
    [ "$status" -eq 0 ] || echo "missing label: $label"
  done
}

@test "CONTRIBUTING.md requires a Reproduction line on bug PRs" {
  run grep -F '**Reproduction**' "$(contributing)"
  [ "$status" -eq 0 ]
  run grep -iE 'bug' "$(contributing)"
  [ "$status" -eq 0 ]
  run grep -i 'regression test or reproduction' "$(contributing)"
  [ "$status" -eq 0 ]
}
