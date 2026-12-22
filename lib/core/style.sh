#!/usr/bin/env bash
# Output style decisions (issue #213): styled vs plain per stream, color
# tier, glyph set, width, theme roles and control-character escaping.
#
# Every decision is made per call from the environment, so a test (or the
# global --no-color flag) can change the inputs and see the new answer.
#
# Precedence for "is this stream styled?", highest first:
#   1. NO_COLOR (any non-empty value) or GAS_NO_COLOR=true (--no-color) -> plain
#   2. GAS_JSON=true (--json) -> stdout plain
#   3. FORCE_COLOR (non-empty, not 0/false) -> styled
#   4. TERM=dumb -> plain
#   5. the stream is a terminal -> styled, otherwise (pipe, file) plain

# Not readonly: the entry point flips these after parsing global flags, and
# test files source this module more than once.
GAS_NO_COLOR="${GAS_NO_COLOR:-false}"
GAS_JSON="${GAS_JSON:-false}"

GAS_ESC=$'\033'

# Terminal probes, cached by style_init in the calling shell. A probe made
# inside $(...) would test the capture pipe, never the user's terminal, so
# every helper reads these instead of running [ -t ] itself.
GAS_TTY_1="${GAS_TTY_1:-}"
GAS_TTY_2="${GAS_TTY_2:-}"
GAS_TTY_COLS="${GAS_TTY_COLS:-}"

# style_is_tty <fd> — the cached terminal probe for fd 1 or 2; probes
# directly when style_init has not run.
style_is_tty() {
  local cached=""
  case "${1:-1}" in
    1) cached="$GAS_TTY_1" ;;
    2) cached="$GAS_TTY_2" ;;
  esac
  case "$cached" in
    true) return 0 ;;
    false) return 1 ;;
  esac
  [ -t "${1:-1}" ]
}

# True when the user disabled color (NO_COLOR or --no-color).
style_no_color() {
  [[ -n "${NO_COLOR:-}" || "${GAS_NO_COLOR:-false}" == "true" ]]
}

# True when FORCE_COLOR asks for color: any non-empty value except 0/false.
style_force_color() {
  case "${FORCE_COLOR:-}" in
    ""|0|false|FALSE|False) return 1 ;;
    *) return 0 ;;
  esac
}

# style_is_styled <fd> — true when escape sequences may be written to fd
# (1 = stdout, 2 = stderr).
style_is_styled() {
  local fd="${1:-1}"
  style_no_color && return 1
  if [[ "$fd" == "1" && "${GAS_JSON:-false}" == "true" ]]; then
    return 1
  fi
  style_force_color && return 0
  [[ "${TERM:-}" == "dumb" ]] && return 1
  style_is_tty "$fd"
}

# style_is_boxed — true when stdout gets the boxed layout for people, false
# when it gets plain records (a pipe, a file, TERM=dumb) or --json. NO_COLOR
# takes the color off a terminal, not the layout.
style_is_boxed() {
  [[ "${GAS_JSON:-false}" == "true" ]] && return 1
  style_is_styled 1 && return 0
  [[ "${TERM:-}" != "dumb" ]] && style_is_tty 1
}

# style_color_tier <fd> — prints none, 16, 256 or 24bit.
style_color_tier() {
  local fd="${1:-1}"
  if ! style_is_styled "$fd"; then
    echo "none"
    return 0
  fi
  case "${FORCE_COLOR:-}" in
    3) echo "24bit"; return 0 ;;
    2) echo "256"; return 0 ;;
  esac
  case "${COLORTERM:-}" in
    truecolor|24bit) echo "24bit"; return 0 ;;
  esac
  case "${TERM:-}" in
    *-256color|*-256colour|*256color*) echo "256" ;;
    *) echo "16" ;;
  esac
}

# True when the active locale is UTF-8 (LC_ALL > LC_CTYPE > LANG, first
# non-empty wins). An unset or C/POSIX locale selects ASCII glyphs.
style_unicode() {
  local loc="${LC_ALL:-}"
  [[ -z "$loc" ]] && loc="${LC_CTYPE:-}"
  [[ -z "$loc" ]] && loc="${LANG:-}"
  case "$loc" in
    *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) return 0 ;;
    *) return 1 ;;
  esac
}

# style_glyph <name> — prints the glyph for the active locale.
# Names: ok, error, warn, info, bullet, arrow, rule.
style_glyph() {
  local name="$1"
  if style_unicode; then
    case "$name" in
      ok) printf '%s' "✓" ;;
      error) printf '%s' "✗" ;;
      warn) printf '%s' "⚠" ;;
      info) printf '%s' "ℹ" ;;
      bullet) printf '%s' "•" ;;
      arrow) printf '%s' "→" ;;
      rule) printf '%s' "─" ;;
      *) return 1 ;;
    esac
  else
    case "$name" in
      ok) printf '%s' "+" ;;
      error) printf '%s' "x" ;;
      warn) printf '%s' "!" ;;
      info) printf '%s' "i" ;;
      bullet) printf '%s' "*" ;;
      arrow) printf '%s' "->" ;;
      rule) printf '%s' "-" ;;
      *) return 1 ;;
    esac
  fi
}

# style_width — prints the output width: COLUMNS when it is all digits,
# else the `tput cols` style_init read from the terminal, else 80; never
# below 20.
style_width() {
  local width=""
  case "${COLUMNS:-}" in
    ""|*[!0-9]*) ;;
    *) width="$COLUMNS" ;;
  esac
  if [[ -z "$width" ]]; then
    case "$GAS_TTY_COLS" in
      ""|*[!0-9]*) ;;
      *) width="$GAS_TTY_COLS" ;;
    esac
  fi
  [[ -z "$width" ]] && width=80
  # 10# keeps a leading zero decimal (not octal); the length cap keeps a
  # huge value from overflowing the arithmetic.
  if (( ${#width} > 6 )); then
    width=999999
  else
    width=$((10#$width))
  fi
  if (( width < 20 )); then
    width=20
  fi
  echo "$width"
}

# style_sgr_params <role> <tier> — prints the SGR parameters for a theme role.
# Roles: text, title, accent, dim, border, low, mid, high.
# The status roles (accent, low, mid, high) keep the 16-color ANSI codes in
# every tier: those follow the terminal's own palette, so they stay readable
# on light and dark backgrounds. Only dim and border use extended colors.
style_sgr_params() {
  local role="$1" tier="$2"
  case "$tier" in
    24bit)
      case "$role" in
        title) echo "1" ;;
        accent) echo "34" ;;
        dim) echo "38;2;138;138;138" ;;
        border) echo "38;2;98;98;98" ;;
        low) echo "32" ;;
        mid) echo "33" ;;
        high) echo "31" ;;
        *) echo "" ;;
      esac
      ;;
    256)
      case "$role" in
        title) echo "1" ;;
        accent) echo "34" ;;
        dim) echo "38;5;245" ;;
        border) echo "38;5;241" ;;
        low) echo "32" ;;
        mid) echo "33" ;;
        high) echo "31" ;;
        *) echo "" ;;
      esac
      ;;
    16)
      case "$role" in
        title) echo "1" ;;
        accent) echo "34" ;;
        dim) echo "2" ;;
        border) echo "2" ;;
        low) echo "32" ;;
        mid) echo "33" ;;
        high) echo "31" ;;
        *) echo "" ;;
      esac
      ;;
    *) echo "" ;;
  esac
}

# style_paint <fd> <role> <text> — prints text in a theme role for the
# stream fd will be written to; plain streams get the text unchanged.
style_paint() {
  local fd="$1" role="$2" text="$3" tier params
  tier="$(style_color_tier "$fd")"
  params="$(style_sgr_params "$role" "$tier")"
  if [[ -z "$params" ]]; then
    printf '%s' "$text"
  else
    printf '%s[%sm%s%s[0m' "$GAS_ESC" "$params" "$text" "$GAS_ESC"
  fi
}

# style_escape <text> — prints text with control characters made visible:
# ESC and other C0 bytes, DEL and the UTF-8 C1 controls (U+0080-U+009F,
# e.g. the one-byte CSI U+009B) become \xHH, so user-supplied text (a repo
# name, a path, a remote URL) can never move the cursor or recolor the
# terminal. Tab and newline are kept.
style_escape() {
  local text="$1"
  # Anything not printable (in the caller's locale) or holding a C2 lead
  # byte takes the byte walk; plain text is printed as is.
  case "$text" in
    *[![:print:]]*|*$'\xc2'*) ;;
    *) printf '%s' "$text"; return 0 ;;
  esac
  # Walk the raw bytes from od, so the result does not depend on whether
  # this bash honours a function-local LC_ALL (Bash 3.2 does not) and
  # indexes the string by byte or by character.
  local IFS=$' \t\n' out="" hex up byte lead=""
  for hex in $(printf '%s' "$text" | LC_ALL=C od -An -v -tx1); do
    if [[ -n "$lead" ]]; then
      lead=""
      case "$hex" in
        8?|9?)
          printf -v up '%02X' "0x$hex"
          out+="\\xC2\\x$up"
          continue
          ;;
        *) out+=$'\xc2' ;;
      esac
    fi
    case "$hex" in
      09|0a) printf -v byte '%b' "\\x$hex"; out+="$byte" ;;
      0?|1?|7f)
        printf -v up '%02X' "0x$hex"
        out+="\\x$up"
        ;;
      c2) lead=1 ;;
      *) printf -v byte '%b' "\\x$hex"; out+="$byte" ;;
    esac
  done
  [[ -n "$lead" ]] && out+=$'\xc2'
  printf '%s' "$out"
}

# style_init — probes the terminal in the calling shell (fd 1, fd 2 and its
# width), then (re)computes the legacy color variables for stdout. Those are
# kept for callers that still write "${YELLOW}...${NC}" by hand and are
# empty whenever stdout is plain.
style_init() {
  GAS_TTY_1=false
  GAS_TTY_2=false
  GAS_TTY_COLS=""
  [ -t 1 ] && GAS_TTY_1=true
  [ -t 2 ] && GAS_TTY_2=true
  # tput needs a terminfo entry: skip it without a usable TERM, and keep its
  # complaints (an unknown TERM) off the user's screen.
  if [[ "$GAS_TTY_1" == "true" && -n "${TERM:-}" && "${TERM:-}" != "dumb" ]] &&
    command -v tput >/dev/null 2>&1; then
    GAS_TTY_COLS="$(tput cols 2>/dev/null || true)"
  fi
  if style_is_styled 1; then
    RED="${GAS_ESC}[0;31m"
    GREEN="${GAS_ESC}[0;32m"
    YELLOW="${GAS_ESC}[0;33m"
    BLUE="${GAS_ESC}[0;34m"
    NC="${GAS_ESC}[0m"
  else
    RED=""
    GREEN=""
    YELLOW=""
    BLUE=""
    NC=""
  fi
}
