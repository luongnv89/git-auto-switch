#!/usr/bin/env bash
# Render primitives (issue #215): titled boxes, tables and status badges on
# stdout, built on the style.sh decisions, plus plain records for pipes.
#
#   render_box_top "accounts"
#   render_table_begin
#   render_table_column "id" 1
#   render_table_column "status" 1 status
#   render_table_column "email" 2
#   render_table_row "work" ok "me@work.com"
#   render_table
#   render_box_bottom "1 account" "2 workspaces"
#
# The layout follows style_width: from 60 cells up a table that hides its
# lowest-priority columns until it fits, below 60 one block per record,
# below 30 the same blocks without a frame. No line is wider than the width.
#
# Every text argument is untrusted: control characters, tabs, newlines and
# invalid UTF-8 print as \xHH. With ASCII glyphs every byte >= 0x80 does too.
#
# Helpers return through GAS_R_* globals, because a $(...) per cell would fork
# once for every cell of a large table. render_text.sh measures and wraps.

GAS_RENDER_TABLE_MIN=60
GAS_RENDER_FRAME_MIN=30

GAS_R_TIER=""
GAS_R_COLS=0
GAS_R_ROWS=0

# _render_env — reads the width, glyph set and color tier for this call. The
# escape codes are looked up again only when the tier changed.
_render_env() {
  local tier role params
  GAS_R_WIDTH="$(style_width)"
  GAS_R_INNER="$GAS_R_WIDTH"
  if (( GAS_R_WIDTH >= GAS_RENDER_FRAME_MIN )); then
    GAS_R_INNER=$((GAS_R_WIDTH - 4))
  fi
  if style_unicode; then
    GAS_R_TL="╭" GAS_R_TR="╮" GAS_R_BL="╰" GAS_R_BR="╯" GAS_R_ML="├" GAS_R_MR="┤"
    GAS_R_H="─" GAS_R_V="│" GAS_R_OPEN="┐" GAS_R_CLOSE="┌" GAS_R_MORE="…" GAS_R_DOT="·"
    GAS_R_OK="●" GAS_R_WARNING="▲" GAS_R_ERROR="✗"
  else
    GAS_R_TL="+" GAS_R_TR="+" GAS_R_BL="+" GAS_R_BR="+" GAS_R_ML="+" GAS_R_MR="+"
    GAS_R_H="-" GAS_R_V="|" GAS_R_OPEN="[" GAS_R_CLOSE="]" GAS_R_MORE="~" GAS_R_DOT="-"
    GAS_R_OK="+" GAS_R_WARNING="!" GAS_R_ERROR="x"
  fi
  tier="$(style_color_tier 1)"
  if [[ "$tier" != "$GAS_R_TIER" ]]; then
    for role in text title accent dim border low mid high; do
      params="$(style_sgr_params "$role" "$tier")"
      [[ -n "$params" ]] && params="${GAS_ESC}[${params}m"
      printf -v "GAS_R_SGR_$role" '%s' "$params"
    done
    GAS_R_TIER="$tier"
  fi
}

# _render_paint <role> <text> — GAS_R_OUT = text in a theme role.
_render_paint() {
  local var="GAS_R_SGR_$1"
  GAS_R_OUT="$2"
  if [[ -n "$2" && -n "${!var:-}" ]]; then
    GAS_R_OUT="${!var}$2${GAS_ESC}[0m"
  fi
}

# _render_put <painted text> <cells> — prints one line, inside the frame when
# the width has room for one.
_render_put() {
  local pad
  if (( GAS_R_WIDTH < GAS_RENDER_FRAME_MIN )); then
    printf '%s\n' "$1"
    return 0
  fi
  printf -v pad '%*s' $((GAS_R_INNER - $2)) ""
  _render_paint border "$GAS_R_V"
  printf '%s %s%s %s\n' "$GAS_R_OUT" "$1" "$pad" "$GAS_R_OUT"
}

# _render_wrap <role> <text> — prints text over as many lines as it needs.
_render_wrap() {
  local i
  _render_split "$2" "$GAS_R_INNER"
  for (( i = 0; i < ${#GAS_R_LINES[@]}; i++ )); do
    _render_paint "$1" "${GAS_R_LINES[i]}"
    _render_put "$GAS_R_OUT" "${GAS_R_LINEW[i]}"
  done
}

# _render_edge <left> <right> <title> — prints a horizontal frame line with
# the title set into it.
_render_edge() {
  local left="$1$GAS_R_H" title="" rule fill=$((GAS_R_WIDTH - 3))
  if [[ -n "$3" ]]; then
    _render_cut "$3" $((GAS_R_WIDTH - 6))
    fill=$((fill - GAS_R_CELLS - 2))
    left+="$GAS_R_OPEN"
    _render_paint title "$GAS_R_OUT"
    title="$GAS_R_OUT"
  fi
  printf -v rule '%*s' "$fill" ""
  rule="${rule// /$GAS_R_H}$2"
  [[ -n "$3" ]] && rule="$GAS_R_CLOSE$rule"
  _render_paint border "$left"
  left="$GAS_R_OUT"
  _render_paint border "$rule"
  printf '%s%s%s\n' "$left" "$title" "$GAS_R_OUT"
}

# render_box_top [title] — opens a box; without a frame, prints the title.
render_box_top() {
  _render_env
  if (( GAS_R_WIDTH >= GAS_RENDER_FRAME_MIN )); then
    _render_edge "$GAS_R_TL" "$GAS_R_TR" "${1:-}"
  elif [[ -n "${1:-}" ]]; then
    _render_wrap title "$1"
  fi
}

# render_box_divider [title] — separates two sections of a box; without a
# frame, prints an empty line and the title.
render_box_divider() {
  _render_env
  _render_divider "${1:-}"
}

_render_divider() {
  if (( GAS_R_WIDTH >= GAS_RENDER_FRAME_MIN )); then
    _render_edge "$GAS_R_ML" "$GAS_R_MR" "$1"
    return 0
  fi
  echo ""
  if [[ -n "$1" ]]; then
    _render_wrap title "$1"
  fi
}

# render_box_line <text> [role] — prints text inside the box, wrapped.
render_box_line() {
  _render_env
  _render_wrap "${2:-text}" "$1"
}

# render_box_bottom [footer part]... — closes a box. The footer parts are
# joined with a middle dot (ASCII: -) under a divider.
render_box_bottom() {
  _render_env
  if [[ $# -gt 0 ]]; then
    _render_divider ""
    _render_join "$@"
    _render_wrap text "$GAS_R_OUT"
  fi
  if (( GAS_R_WIDTH >= GAS_RENDER_FRAME_MIN )); then
    _render_edge "$GAS_R_BL" "$GAS_R_BR" ""
  fi
}

# _render_join <part>... — GAS_R_OUT = the parts joined with the separator dot.
_render_join() {
  GAS_R_OUT="$1"
  shift
  while [[ $# -gt 0 ]]; do
    GAS_R_OUT+=" $GAS_R_DOT $1"
    shift
  done
}

# _render_badge <state> — GAS_R_OUT = the badge text, GAS_R_ROLE = its role.
# Fails for a word that is not a state.
_render_badge() {
  case "$1" in
    ok) GAS_R_OUT="$GAS_R_OK ok" GAS_R_ROLE=low ;;
    warning) GAS_R_OUT="$GAS_R_WARNING warning" GAS_R_ROLE=mid ;;
    error) GAS_R_OUT="$GAS_R_ERROR error" GAS_R_ROLE=high ;;
    *) return 1 ;;
  esac
}

# render_badge <ok|warning|error> — prints a status badge, without a newline.
render_badge() {
  _render_env
  _render_badge "${1:-}" || return 1
  _render_paint "$GAS_R_ROLE" "$GAS_R_OUT"
  printf '%s' "$GAS_R_OUT"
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

# render_table_begin — starts an empty table.
render_table_begin() {
  GAS_R_COLS=0 GAS_R_ROWS=0
  GAS_R_HEAD=() GAS_R_PRIO=() GAS_R_KIND=() GAS_R_CELL=()
}

# render_table_column <header> <priority> [status] — adds a column. The
# highest priority number is hidden first and priority 1 never is. A status
# column shows the words ok, warning and error as badges.
render_table_column() {
  GAS_R_HEAD[GAS_R_COLS]="$1"
  GAS_R_PRIO[GAS_R_COLS]="$2"
  GAS_R_KIND[GAS_R_COLS]="${3:-}"
  GAS_R_COLS=$((GAS_R_COLS + 1))
}

# render_table_row <value>... — adds a record, one value per column.
render_table_row() {
  local value i=$((GAS_R_ROWS * GAS_R_COLS))
  if [[ $# -ne "$GAS_R_COLS" ]]; then
    echo "render_table_row: got $# values for $GAS_R_COLS columns" >&2
    return 1
  fi
  for value in "$@"; do
    GAS_R_CELL[i]="$value"
    i=$((i + 1))
  done
  GAS_R_ROWS=$((GAS_R_ROWS + 1))
}

# render_table [stacked] — prints the table inside an open box, in the layout
# the width allows; "stacked" asks for one block per record at any width.
# A table without records prints nothing. Print a table once: the cells are
# escaped in place.
render_table() {
  _render_env
  if (( GAS_R_ROWS == 0 )); then
    return 0
  fi
  _render_table_measure
  if [[ "${1:-}" == "stacked" ]] || (( GAS_R_WIDTH < GAS_RENDER_TABLE_MIN )); then
    _render_table_stacked
  else
    _render_table_wide
  fi
}

# _render_table_measure — escapes every header and value once and sets
# GAS_R_CELLW, GAS_R_CELLR (role), GAS_R_HEADW and GAS_R_COLW.
_render_table_measure() {
  local i col count=$((GAS_R_ROWS * GAS_R_COLS))
  GAS_R_CELLW=() GAS_R_CELLR=() GAS_R_HEADW=() GAS_R_COLW=()
  for (( col = 0; col < GAS_R_COLS; col++ )); do
    _render_cut "${GAS_R_HEAD[col]}" 999999
    GAS_R_HEAD[col]="$GAS_R_OUT" GAS_R_HEADW[col]="$GAS_R_CELLS"
    GAS_R_COLW[col]="$GAS_R_CELLS"
  done
  for (( i = 0; i < count; i++ )); do
    col=$((i % GAS_R_COLS))
    if [[ "${GAS_R_KIND[col]}" == "status" ]] && _render_badge "${GAS_R_CELL[i]}"; then
      # The glyph is one cell wide, whatever ${#...} counts.
      GAS_R_CELLS=$((${#GAS_R_CELL[i]} + 2))
    else
      GAS_R_ROLE=text
      _render_cut "${GAS_R_CELL[i]}" 999999
    fi
    GAS_R_CELL[i]="$GAS_R_OUT" GAS_R_CELLW[i]="$GAS_R_CELLS" GAS_R_CELLR[i]="$GAS_R_ROLE"
    if (( GAS_R_CELLS > GAS_R_COLW[col] )); then
      GAS_R_COLW[col]="$GAS_R_CELLS"
    fi
  done
}

# _render_table_fit — hides the lowest-priority columns until the rest fit
# (GAS_R_HIDDEN = their headers), then narrows the widest of what is left.
_render_table_fit() {
  local col last widest total prio top max
  GAS_R_SHOWN=() GAS_R_HIDDEN=""
  for (( col = 0; col < GAS_R_COLS; col++ )); do
    GAS_R_SHOWN[col]=1
    if (( GAS_R_COLW[col] > GAS_R_INNER )); then
      GAS_R_COLW[col]="$GAS_R_INNER"
    fi
  done
  while :; do
    # Bash 3.2 evaluates a subscript even after a short-circuit, so the best
    # values so far are kept here instead of being read through last/widest.
    total=-2 last=-1 widest=0 top=2 max=0
    for (( col = 0; col < GAS_R_COLS; col++ )); do
      if (( GAS_R_SHOWN[col] == 0 )); then
        continue
      fi
      total=$((total + GAS_R_COLW[col] + 2))
      prio="${GAS_R_PRIO[col]}"
      if (( prio >= top )); then
        last="$col" top="$prio"
      fi
      if (( GAS_R_COLW[col] > max )); then
        widest="$col" max="${GAS_R_COLW[col]}"
      fi
    done
    if (( total <= GAS_R_INNER )); then
      break
    elif (( last >= 0 )); then
      GAS_R_SHOWN[last]=0
    elif (( max > 1 )); then
      GAS_R_COLW[widest]=$((max - 1))
    else
      break
    fi
  done
  for (( col = 0; col < GAS_R_COLS; col++ )); do
    if (( GAS_R_SHOWN[col] == 0 )); then
      GAS_R_HIDDEN+="${GAS_R_HIDDEN:+, }${GAS_R_HEAD[col]}"
    fi
  done
}

# _render_table_wide — a header row, one line per record and a last line that
# names the hidden columns or, when none is hidden, says that values were cut.
_render_table_wide() {
  local row col i text cells role line used pad cut=""
  _render_table_fit
  for (( row = -1; row < GAS_R_ROWS; row++ )); do
    line="" used=0 pad=0
    for (( col = 0; col < GAS_R_COLS; col++ )); do
      if (( GAS_R_SHOWN[col] == 0 )); then
        continue
      fi
      if (( row < 0 )); then
        text="${GAS_R_HEAD[col]}" cells="${GAS_R_HEADW[col]}" role=title
      else
        i=$((row * GAS_R_COLS + col))
        text="${GAS_R_CELL[i]}" cells="${GAS_R_CELLW[i]}" role="${GAS_R_CELLR[i]}"
      fi
      if (( cells > GAS_R_COLW[col] )); then
        _render_cut "$text" "${GAS_R_COLW[col]}"
        text="$GAS_R_OUT" cells="$GAS_R_CELLS"
        (( row < 0 )) || cut=1
      fi
      _render_paint "$role" "$text"
      printf -v line '%s%*s%s' "$line" "$pad" "" "$GAS_R_OUT"
      used=$((used + pad + cells))
      pad=$((GAS_R_COLW[col] - cells + 2))
    done
    _render_put "$line" "$used"
    if (( row < 0 )); then
      _render_divider ""
    fi
  done
  if [[ -n "$GAS_R_HIDDEN" ]]; then
    _render_join "hidden: $GAS_R_HIDDEN" "all fields: --json"
    _render_wrap dim "$GAS_R_OUT"
  elif [[ -n "$cut" ]]; then
    _render_join "values cut" "all fields: --json"
    _render_wrap dim "$GAS_R_OUT"
  fi
}

# _render_table_stacked — one "header  value" line per field and a divider
# between records. Values wrap and are never cut. When the headers take more
# than half the width, each value goes under its header instead.
_render_table_stacked() {
  local row col i n label=0 indent below="" lead leadw role
  for (( col = 0; col < GAS_R_COLS; col++ )); do
    if (( GAS_R_HEADW[col] > label )); then
      label="${GAS_R_HEADW[col]}"
    fi
  done
  indent=$((label + 2))
  if (( indent > GAS_R_INNER / 2 )); then
    below=1 indent=2
  fi
  for (( row = 0; row < GAS_R_ROWS; row++ )); do
    if (( row > 0 )); then
      _render_divider ""
    fi
    for (( col = 0; col < GAS_R_COLS; col++ )); do
      i=$((row * GAS_R_COLS + col)) lead="" leadw=0
      role="${GAS_R_CELLR[i]}"
      if [[ -n "$below" ]]; then
        _render_wrap title "${GAS_R_HEAD[col]}"
      else
        _render_paint title "${GAS_R_HEAD[col]}"
        lead="$GAS_R_OUT" leadw="${GAS_R_HEADW[col]}"
      fi
      _render_split "${GAS_R_CELL[i]}" $((GAS_R_INNER - indent))
      for (( n = 0; n < ${#GAS_R_LINES[@]}; n++ )); do
        _render_paint "$role" "${GAS_R_LINES[n]}"
        printf -v lead '%s%*s%s' "$lead" $((indent - leadw)) "" "$GAS_R_OUT"
        _render_put "$lead" $((indent + GAS_R_LINEW[n]))
        lead="" leadw=0
      done
    done
  done
}
