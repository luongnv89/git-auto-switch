#!/usr/bin/env bash
#
# run-bats.sh - run the whole bats suite, several files at a time.
#
# `bats test/` runs the files one after another (about 90 s on a laptop);
# one bats process per file brings that under the 60 s pre-push budget
# without needing GNU parallel, which `bats --jobs` requires.
#
# Usage: scripts/run-bats.sh        BATS_JOBS=<n> overrides the 4 workers
#

set -euo pipefail

# Git exports GIT_DIR, GIT_INDEX_FILE, ... to its hooks. The suite creates
# throwaway repositories, so drop them or its git calls hit this repository.
# shellcheck disable=SC2046  # one variable name per line, split on purpose
unset $(git rev-parse --local-env-vars)

cd "$(dirname "${BASH_SOURCE[0]}")/.."

# Print a file's output only when it fails. xargs exits non-zero if any did.
# shellcheck disable=SC2016  # $1 and $out belong to the inner bash
if printf '%s\0' test/*.bats | xargs -0 -P "${BATS_JOBS:-4}" -n 1 bash -c '
  out=$(bats "$1" 2>&1) || { printf "%s\n%s\n" "== $1" "$out"; exit 1; }
' _; then
  echo "run-bats: all files passed"
else
  echo "run-bats: failures above" >&2
  exit 1
fi
