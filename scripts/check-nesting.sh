#!/usr/bin/env bash
#
# check-nesting.sh — indentation-based nesting counter (issue #113, F-CLEAN-006).
#
# Measures the deepest indentation level in the given shell files, one level
# per 2-space indent unit (this repo's indent). Lines inside embedded
# multi-line single-quoted strings (jq programs) and heredocs are data, not
# shell control flow, so they are excluded — the same exclusion the issue's
# hotspot analysis applied.
#
# Usage: scripts/check-nesting.sh [max-level] [file ...]
#   max-level   allowed maximum nesting level (default 3)
#   files       files to measure (default: the two issue #113 hotspots)
#
# Prints one line per file; exits 0 when every file is within the limit,
# 1 otherwise.

set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

max_level=3
case "${1:-}" in
  ''|*[!0-9]*) ;;
  *) max_level="$1"; shift ;;
esac
if [[ $# -eq 0 ]]; then
  set -- lib/state/state.sh lib/commands/audit.sh
fi

status=0
for file in "$@"; do
  if [[ ! -f "$file" ]]; then
    echo "check-nesting: $file: no such file" >&2
    status=1
    continue
  fi
  # sq/dq are built inside awk (sprintf %c) so this program carries no literal
  # single quote that would terminate the shell quoting.
  result=$(awk '
    BEGIN {
      sq = sprintf("%c", 39); dq = sprintf("%c", 34)
      in_str = 0; in_doc = 0; doc_tag = ""; max = 0; maxline = 0
    }
    {
      line = $0
      if (in_doc) {
        if (line == doc_tag) in_doc = 0
        next
      }
      if (in_str) {
        if (line ~ ("^[ \t]*" sq "[ \t]*$")) in_str = 0
        next
      }
      # Heredoc opener: <<TAG, <<-TAG, or a quoted TAG. A herestring
      # (<<<) never matches: no identifier follows the second <.
      if (line ~ ("<<-?[ \t]*[" sq dq "]?[A-Za-z_][A-Za-z0-9_]*")) {
        rest = line
        sub(/^.*<</, "", rest)
        sub(/^-?[ \t]*/, "", rest)
        if (substr(rest, 1, 1) == sq || substr(rest, 1, 1) == dq) rest = substr(rest, 2)
        tag = rest
        sub(/[^A-Za-z0-9_].*$/, "", tag)
        in_doc = 1
        doc_tag = tag
        next
      }
      # Multi-line single-quoted string opener: an assignment whose line ends
      # with an equals sign plus the quote character. The closer is a line
      # holding only that quote.
      if (line ~ ("=[ \t]*" sq "[ \t]*$")) {
        in_str = 1
        next
      }
      match(line, /^ */)
      level = int(RLENGTH / 2)
      if (level > max) { max = level; maxline = NR }
    }
    END { printf "%d %d\n", max, maxline }
  ' "$file")
  level="${result%% *}"
  line_no="${result##* }"
  if [[ "$level" -gt "$max_level" ]]; then
    echo "$file: max nesting level $level (line $line_no) exceeds the limit $max_level"
    status=1
  else
    echo "$file: max nesting level $level (line $line_no) within the limit $max_level"
  fi
done

exit "$status"
