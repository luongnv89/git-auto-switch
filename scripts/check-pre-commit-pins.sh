#!/usr/bin/env bash
# Guard (plan tasks 2.3 / 4.3): every remote hook repo in
# .pre-commit-config.yaml must pin `rev` to a full 40-hex commit SHA — no
# floating tags or branches, so a moved upstream tag cannot change what
# the hooks execute. Asserted by the pre-commit autoupdate workflow
# (.github/workflows/pre-commit-autoupdate.yml) before every autoupdate.
#
# Usage: bash scripts/check-pre-commit-pins.sh [config-file]

set -euo pipefail

CONFIG="${1:-.pre-commit-config.yaml}"
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

if [[ ! -f "$CONFIG" ]]; then
  echo "✗ $CONFIG not found" >&2
  exit 1
fi

count=0
fail=0
while IFS= read -r rev; do
  count=$((count + 1))
  if ! [[ "$rev" =~ ^[0-9a-f]{40}$ ]]; then
    echo "✗ $CONFIG: hook rev is not a pinned 40-hex SHA: '$rev'" >&2
    fail=1
  fi
done < <(grep -E '^[[:space:]]*rev:' "$CONFIG" \
  | sed -E 's/^[[:space:]]*rev:[[:space:]]*//; s/[[:space:]]+#.*$//')

if [[ "$fail" -ne 0 ]]; then
  echo "✗ $count hook rev(s) found, at least one is not a pinned full SHA" >&2
  exit 1
fi

echo "✓ all $count hook revs in $CONFIG are pinned to 40-hex SHAs"
