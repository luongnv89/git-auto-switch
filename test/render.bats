#!/usr/bin/env bats

# Render primitives (issue #215): lib/core/render.sh and render_text.sh.

load test_helper

ESC=$'\033'
HEADERS=(id status name email "ssh alias" workspaces "git name")
WORK=(work ok "Work" "me@work.example.com" gh-work "/home/me/workspace/work, /srv/other" "José 日")
HOME_=(home warning "Home" "someone.with.a.long.name@home.example.com" gh-home "/home/me/workspace/home" "Doe")
OLD=(old error "Old" "old@example.com" gh-old "/old" "Old Name")

# The box runs as a script, so the primitives are tested under the same
# `set -euo pipefail` as the CLI.
write_box_script() {
  BOX="$TEST_TEMP_DIR/box.sh"
  {
    echo 'set -euo pipefail'
    echo 'source "$PROJECT_ROOT/lib/core/style.sh"'
    echo 'source "$PROJECT_ROOT/lib/core/render_text.sh"'
    echo 'source "$PROJECT_ROOT/lib/core/render.sh"'
    cat
  } > "$BOX"
}

# A box with every primitive, around a table whose columns cannot all fit in
# 80 cells.
accounts_box() {
  write_box_script <<EOF
render_box_top "accounts"
render_table_begin
render_table_column "id" 1
render_table_column "status" 1 status
render_table_column "name" 1
render_table_column "email" 2
render_table_column "ssh alias" 3
render_table_column "workspaces" 4
render_table_column "git name" 5
render_table_row $(printf '%q ' "${WORK[@]}")
render_table_row $(printf '%q ' "${HOME_[@]}")
render_table_row $(printf '%q ' "${OLD[@]}")
render_table \${1:-}
render_box_divider "notes"
render_box_line "A sentence that is too long for one line of any of the tested widths, so it wraps." mid
render_box_line "gas list" accent
render_box_bottom "3 accounts" "4 workspaces"
EOF
}

# strip_sgr — drops the color codes of $output.
strip_sgr() {
  printf '%s\n' "$output" | LC_ALL=C sed "s/$ESC\[[0-9;]*m//g"
}

# lines_wider_than <width> — prints the lines of $output wider than <width>.
# 日 is the only wide character in the fixtures. Dropping the UTF-8
# continuation bytes leaves one byte per character in every locale.
lines_wider_than() {
  strip_sgr | LC_ALL=C sed 's/日/xx/g' | LC_ALL=C tr -d '\200-\277' |
    LC_ALL=C awk -v max="$1" 'length($0) > max'
}

# joined — $output without colors, frame, blanks and line breaks, so a value
# that wrapped is one string again.
joined() {
  strip_sgr | sed 's/│//g' | tr -d ' \n'
}

# assert_every_field — every record of accounts_box shows each header next to
# its complete value.
assert_every_field() {
  local text badge i value
  text="$(joined)"
  for i in 0 1 2 3 4 5 6; do
    for value in "${WORK[i]}" "${HOME_[i]}" "${OLD[i]}"; do
      case "$i:$value" in
        1:ok) value="●ok" ;;
        1:warning) value="▲warning" ;;
        1:error) value="✗error" ;;
      esac
      value="${HEADERS[i]}$value"
      [[ "$text" == *"${value// /}"* ]] || { echo "missing: $value"; return 1; }
    done
  done
}

@test "no line is wider than the width at 80, 60, 40 and 24" {
  accounts_box
  local width loc
  for loc in C.UTF-8 C; do
    for width in 80 60 40 24 20; do
      run env LC_ALL="$loc" FORCE_COLOR=1 COLUMNS="$width" bash "$BOX"
      [ "$status" -eq 0 ]
      [[ "$output" == *"$ESC["* ]]
      [ "${#lines[@]}" -gt 8 ]
      [ -z "$(lines_wider_than "$width")" ]
    done
  done
}

@test "every framed line is exactly as wide as the box" {
  accounts_box
  local width
  for width in 80 60 40; do
    run env LC_ALL=C.UTF-8 COLUMNS="$width" bash "$BOX"
    [ "$status" -eq 0 ]
    [ "$(lines_wider_than $((width - 1)) | wc -l)" -eq "${#lines[@]}" ]
  done
}

@test "stacked (40) and frameless (24) layouts keep every field of every record" {
  accounts_box
  run env LC_ALL=C.UTF-8 COLUMNS=40 bash "$BOX"
  [ "$status" -eq 0 ]
  [[ "$output" == *"╭"* ]]
  assert_every_field

  run env LC_ALL=C.UTF-8 COLUMNS=24 bash "$BOX"
  [ "$status" -eq 0 ]
  # One glyph at a time: in the C locale a bracket set matches single bytes,
  # and the badge glyphs share their first byte with the frame.
  local glyph
  for glyph in ╭ ╮ ╰ ╯ ├ ┤ ┐ ┌ ─ │; do
    [[ "$output" != *"$glyph"* ]] || { echo "frame glyph: $glyph"; return 1; }
  done
  assert_every_field
}

@test "headers wider than half the line go above their values" {
  accounts_box
  run env LC_ALL=C.UTF-8 COLUMNS=20 bash "$BOX"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "id" ]
  [ "${lines[2]}" = "  work" ]
  assert_every_field
}

@test "render_table stacked shows one block per record on a wide terminal" {
  accounts_box
  run env LC_ALL=C.UTF-8 COLUMNS=120 bash "$BOX" stacked
  [ "$status" -eq 0 ]
  [[ "$output" != *"hidden:"* ]]
  assert_every_field
}

@test "the layout changes at 60 and at 30 cells" {
  accounts_box
  run env LC_ALL=C.UTF-8 COLUMNS=60 bash "$BOX"
  [[ "$output" == *"hidden:"* ]]
  run env LC_ALL=C.UTF-8 COLUMNS=59 bash "$BOX"
  [[ "$output" != *"hidden:"* ]]
  [[ "$output" == *"│ id          work "* ]]

  run env LC_ALL=C.UTF-8 COLUMNS=30 bash "$BOX"
  [[ "${lines[0]}" == "╭─┐accounts┌"* ]]
  run env LC_ALL=C.UTF-8 COLUMNS=29 bash "$BOX"
  [ "${lines[0]}" = "accounts" ]
}

@test "at 60 every hidden column is named in the hidden: line" {
  accounts_box
  run env LC_ALL=C.UTF-8 COLUMNS=60 bash "$BOX"
  [ "$status" -eq 0 ]
  local text header names
  text="$(joined)"
  [[ "$text" == *"hidden:"*"·allfields:--json"* ]]
  names="${text#*hidden:}"
  names="${names%%·*}"
  # The header row is the second line: a column is there or in the list.
  for header in "${HEADERS[@]}"; do
    if [[ "${lines[1]}" == *" $header "* ]]; then
      [[ ",$names," != *",${header// /},"* ]]
    else
      [[ ",$names," == *",${header// /},"* ]]
    fi
  done
  # Priority 1 stays, and the lowest priorities go first.
  [[ "${lines[1]}" == "│ id "*" status "*" name "* ]]
  [[ ",$names," == *",workspaces,gitname," ]]
}

@test "columns are hidden lowest priority first, only as many as needed" {
  write_box_script <<'EOF'
render_table_begin
render_table_column "a" 1
render_table_column "c" 3
render_table_column "b" 2
render_table_row "$(printf 'a%.0s' {1..20})" "$(printf 'c%.0s' {1..20})" "$(printf 'b%.0s' {1..20})"
render_table
EOF
  # 20 + 2 + 20 + 2 + 20 = 64 cells inside a 4-cell frame.
  run env LC_ALL=C COLUMNS=68 bash "$BOX"
  [[ "$output" != *"hidden:"* ]]
  run env LC_ALL=C COLUMNS=67 bash "$BOX"
  [[ "$output" == *"hidden: c - all fields: --json"* ]]
  [[ "$output" == *"bbbb"* ]]
}

@test "priority 1 values that do not fit are cut with an ellipsis" {
  write_box_script <<'EOF'
render_table_begin
render_table_column "path" 1
render_table_column "status" 1 status
render_table_row "/$(printf 'x%.0s' {1..90})" ok
render_table_row "$(printf '日%.0s' {1..60})" error
render_table
EOF
  run env LC_ALL=C.UTF-8 COLUMNS=60 bash "$BOX"
  [ "$status" -eq 0 ]
  [ -z "$(lines_wider_than 60)" ]
  [[ "$output" == *"x…  ● ok"* ]]
  [[ "$output" == *"日…"*"✗ error"* ]]
  [ "$(grep -cF "│ values cut · all fields: --json " <<< "$output")" -eq 1 ]

  run env LC_ALL=C COLUMNS=60 bash "$BOX"
  [ -z "$(lines_wider_than 60)" ]
  [[ "$output" == *"x~  + ok"* ]]
  [ -z "$(printf '%s' "$output" | LC_ALL=C tr -d '\000-\177')" ]
}

@test "values cut is said only when a value was cut and no column is hidden" {
  write_box_script <<'EOF'
render_table_begin
render_table_column "$1" 1
render_table_column "note" "$3"
render_table_row "$2" "n"
render_table
EOF
  local long
  long="$(printf 'x%.0s' {1..90})"
  run env LC_ALL=C COLUMNS=60 bash "$BOX" path "$long" 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"| values cut - all fields: --json "* ]]

  # A hidden column has its own line, which already points to --json.
  run env LC_ALL=C COLUMNS=60 bash "$BOX" path "$long" 2
  [ "$status" -eq 0 ]
  [[ "$output" == *"x~"*"hidden: note - all fields: --json"* ]]
  [[ "$output" != *"values cut"* ]]

  # Everything fits, or only a header was cut.
  run env LC_ALL=C COLUMNS=60 bash "$BOX" path short 1
  [ "$status" -eq 0 ]
  [[ "$output" != *"values cut"* ]]
  run env LC_ALL=C COLUMNS=60 bash "$BOX" "$long" short 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"x~"* ]]
  [[ "$output" != *"values cut"* ]]
}

@test "ASCII glyph mode output contains no byte >= 0x80" {
  accounts_box
  local width
  for width in 80 60 40 24; do
    run env LC_ALL=C COLUMNS="$width" bash "$BOX"
    [ "$status" -eq 0 ]
    [ -n "$output" ]
    [ -z "$(printf '%s' "$output" | LC_ALL=C tr -d '\000-\177')" ]
  done
  # The user's own text is escaped, not dropped.
  [[ "$(joined)" == *'Jos\xC3\xA9'* ]]

  run env LC_ALL=C COLUMNS=60 bash "$BOX"
  [[ "${lines[0]}" == "+-[accounts]-"*"-+" ]]
  [[ "$output" == *"| work  + ok       Work"* ]]
  [[ "$output" == *"| home  ! warning  Home"* ]]
  [[ "$output" == *"| old   x error    Old"* ]]
}

@test "the title is set into the top border and a long one is cut" {
  write_box_script <<'EOF'
render_box_top "$1"
render_box_bottom
EOF
  run env LC_ALL=C.UTF-8 COLUMNS=30 bash "$BOX" "accounts"
  [ "${lines[0]}" = "╭─┐accounts┌─────────────────╮" ]
  [ "${lines[1]}" = "╰────────────────────────────╯" ]

  run env LC_ALL=C.UTF-8 COLUMNS=30 bash "$BOX" ""
  [ "${lines[0]}" = "╭────────────────────────────╮" ]

  run env LC_ALL=C.UTF-8 COLUMNS=30 bash "$BOX" "a title that is far too long for this box"
  [ "${lines[0]}" = "╭─┐a title that is far too…┌─╮" ]
}

@test "roles: headers in title, footer in text, hidden: line dim, badges in their colors" {
  accounts_box
  run env LC_ALL=C.UTF-8 TERM=xterm COLORTERM= FORCE_COLOR=1 COLUMNS=80 bash "$BOX"
  [[ "${lines[1]}" == *"${ESC}[1mid${ESC}[0m"*"${ESC}[1mstatus${ESC}[0m"* ]]
  [[ "$output" == *"${ESC}[2mhidden: "* ]]
  [[ "$output" == *"${ESC}[32m● ok${ESC}[0m"* ]]
  [[ "$output" == *"${ESC}[33m▲ warning${ESC}[0m"* ]]
  [[ "$output" == *"${ESC}[31m✗ error${ESC}[0m"* ]]
  [[ "$output" == *"${ESC}[34mgas list${ESC}[0m"* ]]
  # The footer follows the border's reset with no color of its own.
  [[ "$output" == *"│${ESC}[0m 3 accounts · 4 workspaces "* ]]

  # Stacked labels are headers too, beside their values (40) or above (20).
  run env LC_ALL=C.UTF-8 TERM=xterm COLORTERM= FORCE_COLOR=1 COLUMNS=40 bash "$BOX"
  [[ "${lines[1]}" == *" ${ESC}[1mid${ESC}[0m  "*"work "* ]]
  run env LC_ALL=C.UTF-8 TERM=xterm COLORTERM= FORCE_COLOR=1 COLUMNS=20 bash "$BOX"
  [ "${lines[1]}" = "${ESC}[1mid${ESC}[0m" ]
  [ "${lines[2]}" = "  work" ]

  run env NO_COLOR=1 FORCE_COLOR=1 LC_ALL=C.UTF-8 COLUMNS=80 bash "$BOX"
  [[ "$output" == *"● ok"* ]]
  [[ "$output" != *"$ESC"* ]]
}

@test "render_badge prints a badge and rejects an unknown state" {
  export LC_ALL=C.UTF-8
  run render_badge ok
  [ "$output" = "● ok" ]
  run render_badge warning
  [ "$output" = "▲ warning" ]
  run render_badge error
  [ "$output" = "✗ error" ]
  run render_badge bogus
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "a value containing ESC, a tab or a newline is escaped in every layout" {
  write_box_script <<'EOF'
value=$'a\tb\033[31mc\nd\xc2\x9be\xffz'
render_box_top "$value"
render_table_begin
render_table_column "id" 1
render_table_row "$value"
render_table
render_box_line "$value"
render_box_bottom "$value"
EOF
  local width escaped='a\x09b\x1B[31mc\x0Ad\xC2\x9Be\xFFz'
  for width in 80 40; do
    run env LC_ALL=C.UTF-8 COLUMNS="$width" bash "$BOX"
    [ "$status" -eq 0 ]
    [[ "${lines[0]}" == *"┐${escaped:0:20}"* ]]
    [ "$(grep -cF "$escaped" <<< "$output")" -ge 3 ]
    [[ "$output" != *[$'\t'"$ESC"]* ]]
    [ -z "$(lines_wider_than "$width")" ]
  done
}

@test "bidi controls and malformed UTF-8 are escaped" {
  write_box_script <<'EOF'
render_box_line $'a\xe2\x80\xaeb\xe2\x81\xa6c'
render_box_line $'d\xe2\x80\xa8e\xe0\x80\xaff'
render_box_line $'g\xed\xa0\x80h\xe2\x82'
render_box_line $'\xe2\x82\xac'
EOF
  run env LC_ALL=C.UTF-8 COLUMNS=60 bash "$BOX"
  [ "$status" -eq 0 ]
  [[ "${lines[0]}" == *'a\xE2\x80\xAEb\xE2\x81\xA6c '* ]]
  [[ "${lines[1]}" == *'d\xE2\x80\xA8e\xE0\x80\xAFf '* ]]
  [[ "${lines[2]}" == *'g\xED\xA0\x80h\xE2\x82 '* ]]
  [[ "${lines[3]}" == *$' \xe2\x82\xac '* ]]
}

@test "combining marks, emoji, symbols and wide characters have the right cell width" {
  write_box_script <<'EOF'
_render_env
# e + U+0301, U+1F389, U+231A, U+26A0
for text in $'e\xcc\x81' $'\xf0\x9f\x8e\x89' $'\xe2\x8c\x9a' $'\xe2\x9a\xa0'; do
  _render_split "$text" 10
  echo "${#GAS_R_LINES[@]} ${GAS_R_LINEW[0]} ${GAS_R_LINES[0]}"
done
# Two wide characters in 2 cells: the first leaves no room for the ellipsis.
_render_cut $'\xe6\x97\xa5\xe6\x9c\xac' 2
echo "$GAS_R_CELLS $GAS_R_OUT"
EOF
  run env LC_ALL=C.UTF-8 bash "$BOX"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = $'1 1 e\xcc\x81' ]
  [ "${lines[1]}" = $'1 2 \xf0\x9f\x8e\x89' ]
  [ "${lines[2]}" = $'1 2 \xe2\x8c\x9a' ]
  [ "${lines[3]}" = $'1 2 \xe2\x9a\xa0' ]
  [ "${lines[4]}" = $'1 \xe2\x80\xa6' ]
}

@test "plain records keep their field count and do not depend on width or locale" {
  write_box_script <<'EOF'
render_plain_row "id" $'a\tb' "" $'line\nbreak\n' $'\033[31mred' "José" ""
EOF
  local expected=$'id\ta\\x09b\t\tline\\x0Abreak\\x0A\t\\x1B[31mred\tJosé\t'
  local width loc
  for loc in C.UTF-8 C; do
    for width in 24 200; do
      run env LC_ALL="$loc" COLUMNS="$width" bash "$BOX"
      [ "$status" -eq 0 ]
      [ "$output" = "$expected" ]
      [ "$(printf '%s\n' "$output" | awk -F'\t' '{print NF}')" -eq 7 ]
    done
  done
}

@test "the width is right when the UTF-8 locale is not installed" {
  # Bash then counts bytes, while style_unicode still selects Unicode glyphs.
  accounts_box
  local expected
  expected="$(env LC_ALL=C.UTF-8 COLUMNS=40 bash "$BOX")"
  run bash -c 'LC_ALL=xx_XX.UTF-8 COLUMNS=40 bash "$1" 2>/dev/null' _ "$BOX"
  [ "$status" -eq 0 ]
  [ "$output" = "$expected" ]
}

@test "a row with the wrong number of values fails" {
  render_table_begin
  render_table_column "id" 1
  render_table_column "name" 1
  run render_table_row "only one"
  [ "$status" -ne 0 ]
  [[ "$output" == *"got 1 values for 2 columns"* ]]
}

@test "a table without records prints nothing" {
  render_table_begin
  render_table_column "id" 1
  run render_table
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "sections split a table under one header row, in every layout" {
  write_box_script <<'EOF'
render_box_top "checks"
render_table_begin
render_table_column "id" 1
render_table_column "email" 2
render_table_section "first"
render_table_row "a" "a@example.com"
render_table_row "b" "b@example.com"
render_table_section "second"
render_table_row "c" "c@example.com"
render_table
render_box_bottom
EOF
  LC_ALL=C COLUMNS=60 run bash "$BOX"
  [ "$status" -eq 0 ]
  local rule="-----------------------------------------------"
  [ "$output" = "+-[checks]-$rule-+
| id  email                                                |
+-[first]--$rule-+
| a   a@example.com                                        |
| b   b@example.com                                        |
+-[second]-$rule-+
| c   c@example.com                                        |
+----------$rule-+" ]

  # Stacked, then without a frame.
  LC_ALL=C COLUMNS=40 run bash "$BOX"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^+-\[' <<< "$output")" -eq 3 ]
  [ "$(grep -c '^+--' <<< "$output")" -eq 2 ]
  LC_ALL=C COLUMNS=24 run bash "$BOX"
  [ "$status" -eq 0 ]
  [[ "$output" == "checks"$'\n\n'"first"$'\n'"id     a"* ]]
  [[ "$output" == *$'\n\n'"second"$'\n'"id     c"* ]]
}
