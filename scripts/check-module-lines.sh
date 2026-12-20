#!/usr/bin/env bash
#
# check-module-lines.sh — module line-count guard (issue #175, F-CLEAN-004).
#
# Measures the line count of every shell module in the library tree and
# fails when any module exceeds the 400-line ceiling. The default file list
# is the whole lib/ tree with no whitelist: the ceiling holds across every
# module or the check fails, so a feature PR cannot regrow a module past
# the ceiling undetected.
#
# Usage: scripts/check-module-lines.sh [max-lines] [file ...]
#   max-lines   allowed maximum line count (default 400)
#   files       modules to measure (default: every lib/**/*.sh)
#
# Prints one line per file; exits 0 when every module is within the
# ceiling, 1 otherwise.

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

max_lines=400
case "${1:-}" in
  ''|*[!0-9]*) ;;
  *) max_lines="$1"; shift ;;
esac

status=0
check_one() {
  local file="$1" lines
  if [[ ! -f "$file" ]]; then
    echo "check-module-lines: $file: no such file" >&2
    status=1
    return
  fi
  lines=$(awk 'END{print NR}' "$file")
  if [[ "$lines" -gt "$max_lines" ]]; then
    echo "$file: $lines lines exceeds the ceiling $max_lines"
    status=1
  else
    echo "$file: $lines lines within the ceiling $max_lines"
  fi
}

if [[ $# -eq 0 ]]; then
  while IFS= read -r file; do
    check_one "$file"
  done < <(find lib -name '*.sh' | sort)
else
  for file in "$@"; do
    check_one "$file"
  done
fi

exit "$status"
