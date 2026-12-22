#!/usr/bin/env bash
# Text layer of the render primitives (issue #215): escapes untrusted text,
# measures it in terminal cells, and wraps or cuts it to a width. Also prints
# the plain records for pipes.
#
# Results come back in GAS_R_LINES / GAS_R_LINEW (wrapped lines and their
# widths) and GAS_R_OUT / GAS_R_CELLS (one cut line), without a subshell.

# _render_cp_cells <code point> — GAS_R_CELLS_CP = 0 (combining), 1 or 2 (East
# Asian wide, emoji). When in doubt a range counts as wide: a short line is
# only misaligned, a long one would break the frame.
_render_cp_cells() {
  local cp="$1"
  GAS_R_CELLS_CP=1
  if (( cp < 0x300 )); then
    return 0
  fi
  if (( cp <= 0x36F || (cp >= 0x1AB0 && cp <= 0x1AFF) ||
    (cp >= 0x1DC0 && cp <= 0x1DFF) || (cp >= 0x200B && cp <= 0x200D) ||
    (cp >= 0x20D0 && cp <= 0x20FF) || (cp >= 0xFE00 && cp <= 0xFE0F) ||
    (cp >= 0xFE20 && cp <= 0xFE2F) )); then
    GAS_R_CELLS_CP=0
  elif (( (cp >= 0x1100 && cp <= 0x115F) || (cp >= 0x231A && cp <= 0x23F3) ||
    (cp >= 0x25FD && cp <= 0x27BF && cp != 0x2717) ||
    (cp >= 0x2B1B && cp <= 0x2B55) || (cp >= 0x2E80 && cp <= 0xA4CF) ||
    (cp >= 0xA960 && cp <= 0xA97F) || (cp >= 0xAC00 && cp <= 0xD7A3) ||
    (cp >= 0xF900 && cp <= 0xFAFF) || (cp >= 0xFE10 && cp <= 0xFE6F) ||
    (cp >= 0xFF00 && cp <= 0xFF60) || (cp >= 0xFFE0 && cp <= 0xFFE6) ||
    cp >= 0x16FE0 )); then
    GAS_R_CELLS_CP=2
  fi
}

# The three helpers below share the locals of _render_split_bytes (line,
# width, brk, limit, hard).

_render_push_line() {
  GAS_R_LINES[${#GAS_R_LINES[@]}]="$1"
  GAS_R_LINEW[${#GAS_R_LINEW[@]}]="$2"
}

# _render_push_char <char> <cells> — appends to the line, breaking it at the
# last space (or right here when it has none) once the limit is passed.
_render_push_char() {
  if (( width > 0 && width + $2 > limit )); then
    if [[ "$1" == " " && -z "$hard" ]]; then
      _render_push_line "$line" "$width"
      line="" width=0 brk=0
      return 0
    fi
    if (( brk > 0 )) && [[ -z "$hard" ]]; then
      _render_push_line "${line% *}" "$brk"
      line="${line##* }" width=$((width - brk - 1)) brk=0
    else
      _render_push_line "$line" "$width"
      line="" width=0 brk=0
    fi
  fi
  if [[ "$1" == " " ]]; then
    brk="$width"
  fi
  line+="$1"
  width=$((width + $2))
}

# _render_push_hex <hex byte>... — appends each byte as a visible \xHH.
_render_push_hex() {
  local up
  for up in "$@"; do
    printf -v up '%02X' "0x$up"
    _render_push_char "\\" 1
    _render_push_char "x" 1
    _render_push_char "${up:0:1}" 1
    _render_push_char "${up:1:1}" 1
  done
}

# _render_split_bytes <text> <limit> [hard] — _render_split for text with
# control or non-ASCII bytes. It decodes the UTF-8 itself: bash counts bytes
# when the locale named by LANG is not installed, and Bash 3.2 cannot switch
# locale inside a function.
_render_split_bytes() {
  local limit="$2" hard="${3:-}" line="" width=0 brk=0
  local IFS=$' \t\n' hex byte cp=0 need=0 seq="" char unicode=""
  style_unicode && unicode=1
  for hex in $(printf '%s' "$1" | LC_ALL=C od -An -v -tx1); do
    byte=$((16#$hex))
    if (( need > 0 )); then
      if (( byte >= 0x80 && byte <= 0xBF )); then
        cp=$((cp << 6 | (byte & 0x3F))) seq="$seq $hex" need=$((need - 1))
        if (( need > 0 )); then
          continue
        fi
        # Escaped: C1 controls, line and bidi controls, surrogates, overlong
        # forms and anything past U+10FFFF.
        # shellcheck disable=SC2086 # seq is a list of hex bytes
        if (( cp < 0xA0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF) ||
          (cp >= 0x200E && cp <= 0x200F) || (cp >= 0x2028 && cp <= 0x202E) ||
          (cp >= 0x2066 && cp <= 0x2069) )) ||
          { (( cp < 0x800 )) && [[ "$seq" == *" "*" "* ]]; } ||
          { (( cp < 0x10000 )) && [[ "$seq" == *" "*" "*" "* ]]; }; then
          _render_push_hex $seq
        else
          printf -v char '%b' "\\x${seq// /\\x}"
          _render_cp_cells "$cp"
          _render_push_char "$char" "$GAS_R_CELLS_CP"
        fi
        seq=""
        continue
      fi
      # The sequence broke off: show its bytes, then read this one afresh.
      # shellcheck disable=SC2086 # seq is a list of hex bytes
      _render_push_hex $seq
      need=0 seq=""
    fi
    if (( byte >= 0x20 && byte < 0x7F )); then
      printf -v char '%b' "\\x$hex"
      _render_push_char "$char" 1
    elif [[ -z "$unicode" ]] || (( byte < 0xC2 || byte > 0xF4 )); then
      _render_push_hex "$hex"
    elif (( byte < 0xE0 )); then
      cp=$((byte & 0x1F)) need=1 seq="$hex"
    elif (( byte < 0xF0 )); then
      cp=$((byte & 0x0F)) need=2 seq="$hex"
    else
      cp=$((byte & 0x07)) need=3 seq="$hex"
    fi
  done
  # shellcheck disable=SC2086 # seq is a list of hex bytes
  _render_push_hex $seq
  _render_push_line "$line" "$width"
}

# _render_split <text> <limit> — escapes text and wraps it, at spaces when it
# can, into GAS_R_LINES of at most <limit> cells; GAS_R_LINEW = their widths.
# Empty text gives one empty line.
_render_split() {
  local text="$1" limit="$2" chunk
  GAS_R_LINES=() GAS_R_LINEW=()
  case "$text" in
    *[![:ascii:]]*|*[![:print:]]*) _render_split_bytes "$text" "$limit"; return 0 ;;
  esac
  while (( ${#text} > limit )); do
    chunk="${text:0:limit+1}"
    if [[ "$chunk" == ?*" "* ]]; then
      chunk="${chunk% *}"
      text="${text:${#chunk}+1}"
    else
      chunk="${text:0:limit}"
      text="${text:limit}"
    fi
    _render_push_line "$chunk" "${#chunk}"
  done
  _render_push_line "$text" "${#text}"
}

# _render_cut <text> <limit> — GAS_R_OUT = text, escaped and cut to <limit>
# cells with a trailing ellipsis; GAS_R_CELLS = its width.
_render_cut() {
  local limit="$2"
  _render_split "$1" 999999
  GAS_R_OUT="${GAS_R_LINES[0]}" GAS_R_CELLS="${GAS_R_LINEW[0]}"
  if (( GAS_R_CELLS <= limit )); then
    return 0
  fi
  local text="$GAS_R_OUT"
  GAS_R_OUT="" GAS_R_CELLS=0
  if (( limit > 1 )); then
    GAS_R_LINES=() GAS_R_LINEW=()
    _render_split_bytes "$text" $((limit - 1)) hard
    # A wide character alone can exceed a one-cell limit.
    if (( GAS_R_LINEW[0] < limit )); then
      GAS_R_OUT="${GAS_R_LINES[0]}" GAS_R_CELLS="${GAS_R_LINEW[0]}"
    fi
  fi
  GAS_R_OUT+="$GAS_R_MORE" GAS_R_CELLS=$((GAS_R_CELLS + 1))
}

# render_plain_row <value>... — prints one tab-separated record for a pipe.
# The bytes do not depend on the width or the locale; a tab or newline in a
# value becomes \x09 or \x0A, so the field count is always the argument count.
render_plain_row() {
  local value out="" sep="" tab='\x09' newline='\x0A'
  for value in "$@"; do
    value=${value//$'\t'/"$tab"}
    value=${value//$'\n'/"$newline"}
    out+="$sep$(style_escape "$value")"
    sep=$'\t'
  done
  printf '%s\n' "$out"
}
