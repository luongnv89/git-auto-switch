#!/usr/bin/env bash
#
# kcov-bats-coverage.sh - run the bats suite under kcov and report bash
# coverage, tolerating the documented kcov tracing artifacts (issue #163).
#
# kcov traces bash by injecting BASH_ENV=bash-helper.sh, whose PS4 references
# ${BASH_SOURCE}; under set -u in traced children that expansion is unbound,
# so a known set of tests fails as tracing artifacts rather than product bugs
# (COVERAGE.md records the mechanism and the bash-version-dependent set).
# This script pair-parses the TAP stream and tolerates exactly the
# allowlisted artifacts, matched by test file + test name - never by line
# number: bats reports the failing assertion's line, which drifts as test
# bodies edit (at HEAD 815d56d the same test reported line 657 when the CI
# allowlist was written and line 876 in the CI run 50603153253 log).
#
# Fail closed: a non-allowlisted failure, a missing or malformed diagnostic,
# a missing TAP plan, the bats 'Executed ... instead of expected' warning, a
# result-count mismatch vs the plan, a missing coverage.json, or
# total_lines=0 exits 1. Exit 0 only when every failure is allowlisted and
# the percentage was read from coverage.json.
#
# CI and `make coverage` both run this script, so there is one allowlist
# (issue #274). Only stdout is parsed: kcov writes leftover trace text to
# stderr, and in a shared file that text can cut an 'ok N' line in two.
#
# Usage: scripts/kcov-bats-coverage.sh <kcov-outdir> [summary-file]
#   summary-file: append a Markdown summary to it, only on success. CI passes
#   $GITHUB_STEP_SUMMARY. Relative paths start at the repo root.

set -euo pipefail

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: kcov-bats-coverage.sh <kcov-outdir> [summary-file]" >&2
  exit 2
fi
outdir="$1"
summary="${2:-}"
case "/$outdir/" in
  *"/../"*|*"/./"*)
    echo "kcov-bats-coverage: refusing an outdir with dot components: $outdir" >&2
    exit 2
    ;;
esac
if ! command -v kcov >/dev/null 2>&1; then
  echo "kcov-bats-coverage: kcov not found on PATH; install it per COVERAGE.md" >&2
  exit 1
fi

# Run from the repo root so the relative include-path and test/ resolve.
cd "$(dirname "${BASH_SOURCE[0]}")/.."

workdir="$(mktemp -d)"
trap 'rm -rf "$workdir"' EXIT
tap="$workdir/kcov-bats.tap"
trace="$workdir/kcov-stderr.log"
allowlist="$workdir/allowlist.txt"

# The documented kcov PS4/BASH_SOURCE set -u tracing artifacts, keyed by
# test file + test name (line numbers deliberately not keyed - they drift).
# The first three are the set COVERAGE.md documents; the fourth is verified
# by the CI run 50603153253 log at HEAD 815d56d (the test fails under kcov
# there and passes in the plain suite).
cat > "$allowlist" <<'ALLOWLIST'
test/apply.bats|apply <id> with a stale managed block survives set -u with GAS_REMOVED_* unset (U1)
test/apply.bats|remove_managed_* initialize their collectors with the set -u :- guard (U1, Bash 3.2 safe)
test/remotes.bats|find_git_repos tolerates an unreadable subdirectory under errexit (F-BUG-007, issue #103)
test/applicators.bats|applicators read the flag globals set -u safe when the globals are unset (issue #110)
ALLOWLIST

mkdir -p "$outdir"
if kcov --include-path=lib,git-auto-switch "$outdir" bats --formatter tap test/ > "$tap" 2> "$trace"; then
  status=0
else
  status=$?
fi
cat "$trace" "$tap"
echo "kcov exit status: $status (informational; bats exits 1 whenever the allowlisted artifacts fire, so the TAP assertions below are the gate)"

if ! allowed=$(awk -v allowfile="$allowlist" '
  BEGIN { while ((getline line < allowfile) > 0) allow[line] = 1 }
  /^(not )?ok [0-9]+/ { results++ }
  /^1\.\.[0-9]+/ { plan = $0; sub(/^1\.\./, "", plan); n = plan + 0 }
  /^# bats warning: Executed/ { warn++ }
  /^not ok / {
    if (pending != "") { print "missing diagnostic line after: " pending > "/dev/stderr"; bad++ }
    pending = $0
    sub(/^not ok [0-9]+ /, "", pending)
    next
  }
  pending != "" {
    if ($0 ~ /^# \(in test file .*, line [0-9]+\)$/) {
      file = $0
      sub(/^# \(in test file /, "", file)
      sub(/, line [0-9]+\)$/, "", file)
      if ((file "|" pending) in allow) { allowed++ }
      else { print "non-allowlisted failure: " pending " @ " file > "/dev/stderr"; bad++ }
    } else {
      print "missing or malformed diagnostic line after: " pending > "/dev/stderr"
      bad++
    }
    pending = ""
    next
  }
  END {
    if (pending != "") { print "missing diagnostic line after: " pending > "/dev/stderr"; bad++ }
    if (n == 0) { print "no bats TAP plan line (1..N) in the kcov run output" > "/dev/stderr"; exit 1 }
    if (warn > 0) { print "bats warning line present (executed count differs from expected)" > "/dev/stderr"; exit 1 }
    if (results != n) { printf "TAP result count %d != plan %d (truncated or aborted suite)\n", results, n > "/dev/stderr"; exit 1 }
    if (bad > 0) { printf "%d non-allowlisted failure(s)\n", bad > "/dev/stderr"; exit 1 }
    printf "%d\n", allowed
  }' "$tap"); then
  echo "kcov-bats-coverage: TAP assertions failed (messages above)" >&2
  exit 1
fi

json=""
if [ -d "$outdir" ]; then
  json="$(find "$outdir" -name coverage.json -not -path '*/kcov-merged/*' -print -quit)"
fi
if [ -z "$json" ]; then
  echo "kcov-bats-coverage: kcov produced no coverage.json under $outdir" >&2
  exit 1
fi
if ! stats=$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["percent_covered"], d["covered_lines"], d["total_lines"])' "$json"); then
  echo "kcov-bats-coverage: could not read coverage stats from $json" >&2
  exit 1
fi
read -r percent covered total <<< "$stats"
case $total in
  ''|*[!0-9]*)
    echo "kcov-bats-coverage: could not read total_lines from $json" >&2
    exit 1
    ;;
esac
if [ "$total" -eq 0 ]; then
  echo "kcov-bats-coverage: coverage.json reports total_lines=0 - no coverage data collected; refusing to report" >&2
  exit 1
fi

echo "Bash coverage (kcov): ${percent}% (${covered}/${total} lines, scope: lib/, git-auto-switch)"
echo "Tolerated kcov PS4/BASH_SOURCE tracing artifacts under set -u: ${allowed} allowlisted failure(s) observed (documented in COVERAGE.md)"

if [ -n "$summary" ]; then
  {
    echo "### Bash coverage (kcov)"
    echo ""
    echo "- **${percent}%** bash line coverage (${covered}/${total} lines, scope: lib/, git-auto-switch)"
    echo "- ${allowed} test failure(s) tolerated as kcov PS4/BASH_SOURCE tracing artifacts under set -u, out of these known ones:"
    awk -F'|' '{ printf "  - %s - `%s`\n", $1, $2 }' "$allowlist"
  } >> "$summary"
fi
