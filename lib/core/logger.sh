#!/usr/bin/env bash
# Logging utilities, built on lib/core/style.sh (issue #213): color only on
# a styled stream, ASCII glyphs outside a UTF-8 locale, control characters
# in messages escaped. Info and success go to stdout; warnings, errors and
# hints go to stderr. A command whose stdout is a result for scripts sets
# `local GAS_LOG_FD=2`, which sends info and success to stderr as well.
GAS_LOG_FD=1

# Load the style module when the caller has not (tests source logger.sh on
# its own).
if ! declare -F style_paint >/dev/null 2>&1; then
  # shellcheck source=lib/core/style.sh
  source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/style.sh"
fi
style_init

# _log_line <fd> <role> <glyph> <label> <message>
# label is printed in the role color after the glyph ("error:", "hint:"),
# or omitted when empty.
_log_line() {
  local fd="$1" role="$2" glyph="$3" label="$4" message="$5" prefix
  prefix="$(style_paint "$fd" "$role" "$glyph")"
  if [[ -n "$label" ]]; then
    prefix="$prefix $(style_paint "$fd" "$role" "$label")"
  fi
  message="$(style_escape "$message")"
  if [[ "$fd" == "2" ]]; then
    printf '%s %s\n' "$prefix" "$message" >&2
  else
    printf '%s %s\n' "$prefix" "$message"
  fi
}

log_info() {
  _log_line "$GAS_LOG_FD" accent "$(style_glyph info)" "" "$*"
}

log_success() {
  _log_line "$GAS_LOG_FD" low "$(style_glyph ok)" "" "$*"
}

log_warn() {
  _log_line 2 mid "$(style_glyph warn)" "" "$*"
}

# log_error <message> — prints "✗ error: <message>" on stderr.
log_error() {
  _log_line 2 high "$(style_glyph error)" "error:" "$*"
}

# log_hint <message> — prints "  hint: <message>" on stderr, the follow-up
# to a log_error that tells the user what to do next.
log_hint() {
  local label message
  label="$(style_paint 2 dim "hint:")"
  message="$(style_escape "$*")"
  printf '  %s %s\n' "$label" "$message" >&2
}

# die <message> [hint] — every failure other than a usage error: exit 1.
die() {
  log_error "$1"
  if [[ -n "${2:-}" ]]; then
    log_hint "$2"
  fi
  exit 1
}

# die_usage <message> <hint> — a mistake in how gas was called (unknown
# command, flag or extra argument): exit 2, so scripts can tell it apart from
# the exit 1 of every other failure (issue #214).
die_usage() {
  log_error "$1"
  log_hint "$2"
  exit 2
}
