#!/usr/bin/env bats

# Output style layer (issue #213): lib/core/style.sh and the logger built on it.

load test_helper

ESC=$'\033'

@test "piped stdout contains no ESC byte" {
  run log_info "hello"
  [ "$status" -eq 0 ]
  [[ "$output" == *"hello"* ]]
  [[ "$output" != *"$ESC"* ]]

  run log_success "done"
  [[ "$output" != *"$ESC"* ]]
}

@test "GAS_LOG_FD=2 sends info and success to stderr, styled for stderr (issue #218)" {
  # The probe style_init caches: stdout is a terminal, stderr is a file.
  GAS_TTY_1=true GAS_TTY_2=false TERM=xterm GAS_LOG_FD=2 run --separate-stderr log_info "hello"
  [ -z "$output" ]
  [[ "$stderr" == *" hello" ]]
  [[ "$stderr" != *"$ESC"* ]]
  GAS_LOG_FD=2 run --separate-stderr log_success "done"
  [ -z "$output" ]
  [[ "$stderr" == *" done" ]]
}

@test "NO_COLOR=1 wins over FORCE_COLOR=1 (no ESC byte)" {
  export NO_COLOR=1 FORCE_COLOR=1
  run log_info "hello"
  [[ "$output" == *"hello"* ]]
  [[ "$output" != *"$ESC"* ]]

  run style_is_styled 1
  [ "$status" -ne 0 ]
  run style_is_styled 2
  [ "$status" -ne 0 ]
}

@test "FORCE_COLOR=1 produces ESC sequences" {
  export FORCE_COLOR=1
  run log_info "hello"
  [[ "$output" == *"$ESC["* ]]
  [[ "$output" == *"hello"* ]]

  run log_error "boom"
  [[ "$output" == *"$ESC["* ]]
}

@test "a terminal stdout is colored without FORCE_COLOR" {
  # style_init caches the terminal probe in the calling shell; inside the
  # logger's $(...) a live [ -t 1 ] would always see the capture pipe.
  export TERM=xterm
  unset COLORTERM
  GAS_TTY_1=true
  run log_info "hello"
  [[ "$output" == *"$ESC[34m"* ]]

  GAS_TTY_1=false
  run log_info "hello"
  [[ "$output" != *"$ESC"* ]]
}

@test "the terminal width from style_init is used when COLUMNS is unset" {
  unset COLUMNS
  GAS_TTY_COLS=132
  run style_width
  [ "$output" = "132" ]

  GAS_TTY_COLS=junk
  run style_width
  [ "$output" = "80" ]
}

@test "FORCE_COLOR=0 does not force color" {
  export FORCE_COLOR=0
  run log_info "hello"
  [[ "$output" != *"$ESC"* ]]
}

@test "TERM=dumb is plain and FORCE_COLOR overrides it" {
  export TERM=dumb
  run style_is_styled 1
  [ "$status" -ne 0 ]

  export FORCE_COLOR=1
  run style_is_styled 1
  [ "$status" -eq 0 ]
}

@test "--no-color (GAS_NO_COLOR=true) wins over FORCE_COLOR" {
  export FORCE_COLOR=1
  GAS_NO_COLOR=true
  run log_warn "careful"
  [[ "$output" == *"careful"* ]]
  [[ "$output" != *"$ESC"* ]]
}

@test "--json (GAS_JSON=true) keeps stdout plain but not stderr" {
  export FORCE_COLOR=1
  GAS_JSON=true
  run style_is_styled 1
  [ "$status" -ne 0 ]
  run style_is_styled 2
  [ "$status" -eq 0 ]
}

@test "color tier follows FORCE_COLOR, COLORTERM and TERM" {
  run style_color_tier 1
  [ "$output" = "none" ]

  export FORCE_COLOR=1 TERM=xterm
  unset COLORTERM
  run style_color_tier 1
  [ "$output" = "16" ]

  export TERM=xterm-256color
  run style_color_tier 1
  [ "$output" = "256" ]

  export COLORTERM=truecolor
  run style_color_tier 1
  [ "$output" = "24bit" ]

  export FORCE_COLOR=2 COLORTERM=
  export TERM=xterm
  run style_color_tier 1
  [ "$output" = "256" ]

  export FORCE_COLOR=3
  run style_color_tier 1
  [ "$output" = "24bit" ]
}

@test "every theme role has an escape sequence on a styled stream" {
  export FORCE_COLOR=1 TERM=xterm
  unset COLORTERM
  local role tier
  for tier in 16 256 24bit; do
    for role in title accent dim border low mid high; do
      [ -n "$(style_sgr_params "$role" "$tier")" ]
    done
    [ -z "$(style_sgr_params text "$tier")" ]
  done

  run style_paint 1 high "bad"
  [ "$output" = "${ESC}[31mbad${ESC}[0m" ]
  run style_paint 1 text "plain"
  [ "$output" = "plain" ]
}

@test "a non-UTF-8 locale selects ASCII glyphs" {
  export LC_ALL=C
  run log_success "done"
  [ "$output" = "+ done" ]

  run log_error "boom"
  [ "$output" = "x error: boom" ]

  run log_warn "careful"
  [ "$output" = "! careful" ]

  run style_glyph info
  [ "$output" = "i" ]
}

@test "a UTF-8 locale selects Unicode glyphs; LC_ALL beats LANG" {
  export LC_ALL= LC_CTYPE= LANG=en_US.UTF-8
  run log_success "done"
  [ "$output" = "✓ done" ]

  export LANG=C.utf8
  run style_glyph error
  [ "$output" = "✗" ]

  export LC_ALL=POSIX
  run style_glyph ok
  [ "$output" = "+" ]

  export LC_ALL= LC_CTYPE= LANG=
  run style_glyph ok
  [ "$output" = "+" ]
}

@test "COLUMNS parsing: digits only, minimum 20, default 80" {
  export COLUMNS=120
  run style_width
  [ "$output" = "120" ]

  export COLUMNS=abc
  run style_width
  [ "$output" = "80" ]

  export COLUMNS=12x
  run style_width
  [ "$output" = "80" ]

  export COLUMNS=-5
  run style_width
  [ "$output" = "80" ]

  export COLUMNS=10
  run style_width
  [ "$output" = "20" ]

  export COLUMNS=0090
  run style_width
  [ "$output" = "90" ]

  unset COLUMNS
  run style_width
  [ "$output" = "80" ]
}

@test "errors print as 'error:' with a 'hint:' line on stderr" {
  export LANG=en_US.UTF-8 LC_ALL=
  run bash -c 'source "$1/lib/core/logger.sh"; log_error "boom"; log_hint "try again"' _ "$PROJECT_ROOT"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "✗ error: boom" ]
  [ "${lines[1]}" = "  hint: try again" ]

  # Both go to stderr: nothing reaches stdout.
  run bash -c 'source "$1/lib/core/logger.sh"; log_error "boom" 2>/dev/null; log_hint "x" 2>/dev/null' _ "$PROJECT_ROOT"
  [ -z "$output" ]
}

@test "control characters in user text are escaped" {
  run style_escape $'repo\033[31mred'
  [ "$output" = 'repo\x1B[31mred' ]

  run style_escape $'a\x07b\x7fc'
  [ "$output" = 'a\x07b\x7Fc' ]

  # U+009B, the one-byte CSI, as UTF-8 (C2 9B).
  run style_escape $'x\xc2\x9b2J'
  [ "$output" = 'x\xC2\x9B2J' ]

  run style_escape "plain text é"
  [ "$output" = "plain text é" ]

  run log_info $'name\033]0;pwned\007'
  [[ "$output" != *"$ESC"* ]]
  [[ "$output" == *'name\x1B]0;pwned\x07'* ]]
}

@test "control-character escaping does not depend on the caller's locale" {
  # Bash 3.2 ignores a function-local LC_ALL, so style_escape must give the
  # same bytes whether the caller's locale is UTF-8 or C.
  local loc
  for loc in C.UTF-8 C; do
    export LC_ALL="$loc"
    run style_escape $'x\xc2\x9b2J\033é'
    [ "$output" = 'x\xC2\x9B2J\x1Bé' ]

    run style_escape $'tab\there\nline é'
    [ "$output" = $'tab\there\nline é' ]
  done
}

@test "status roles keep 16-color ANSI codes in every tier" {
  # The terminal's own palette stays readable on light and dark themes.
  local tier
  for tier in 16 256 24bit; do
    [ "$(style_sgr_params accent "$tier")" = "34" ]
    [ "$(style_sgr_params low "$tier")" = "32" ]
    [ "$(style_sgr_params mid "$tier")" = "33" ]
    [ "$(style_sgr_params high "$tier")" = "31" ]
  done
}

@test "legacy color variables are empty on a plain stdout" {
  style_init
  [ -z "$YELLOW" ]
  [ -z "$NC" ]

  export FORCE_COLOR=1
  style_init
  [ "$YELLOW" = "${ESC}[0;33m" ]
  [ "$NC" = "${ESC}[0m" ]
}

@test "logger.sh loads style.sh on its own when sourced first" {
  run bash -c 'source "$1/lib/core/logger.sh"; declare -F style_paint' _ "$PROJECT_ROOT"
  [ "$status" -eq 0 ]
  [ "$output" = "style_paint" ]
}

@test "gas --no-color <cmd> emits no ESC byte" {
  # Control: FORCE_COLOR alone colors the unknown-command error.
  run env FORCE_COLOR=1 bash "$PROJECT_ROOT/git-auto-switch" bogus
  [ "$status" -eq 2 ]
  [[ "$output" == *"$ESC["* ]]

  run env FORCE_COLOR=1 bash "$PROJECT_ROOT/git-auto-switch" --no-color bogus
  [ "$status" -eq 2 ]
  [[ "$output" == *"error: Unknown command: bogus"* ]]
  [[ "$output" == *"hint:"* ]]
  [[ "$output" != *"$ESC"* ]]

  run env FORCE_COLOR=1 bash "$PROJECT_ROOT/git-auto-switch" --no-color list
  [[ "$output" != *"$ESC"* ]]

  run env FORCE_COLOR=1 bash "$PROJECT_ROOT/git-auto-switch" --no-color version
  [ "$status" -eq 0 ]
  [ "$output" = "git-auto-switch version $GAS_VERSION" ]
}

@test "gas --no-color with no command shows help" {
  run bash "$PROJECT_ROOT/git-auto-switch" --no-color
  [ "$status" -eq 0 ]
  [[ "$output" == *"USAGE:"* ]]
  [[ "$output" == *"--no-color"* ]]
}

# no_color_gas <answers> <expected exit code> <gas args>... — runs the CLI on a
# terminal with NO_COLOR=1 and fails when it prints an ESC byte.
no_color_gas() {
  local want="$2"
  printf '%s' "$1" > "$TEST_TEMP_DIR/answers"
  shift 2
  run run_pty "$TEST_TEMP_DIR/answers" env NO_COLOR=1 TERM=xterm-256color \
    GAS_NO_PASSPHRASE=true bash "$PROJECT_ROOT/git-auto-switch" "$@"
  [ "$status" -ne 127 ] || skip "no PTY driver"
  if [[ "$status" -ne "$want" || "$output" == *"$ESC"* ]]; then
    printf 'gas %s: exit %s\n%q\n' "$*" "$status" "$output" >&2
    return 1
  fi
}

@test "NO_COLOR=1 output of every command has no ESC byte on a terminal (issue #220)" {
  mkdir -p "$TEST_TEMP_DIR/bin"
  gas_github_known_host_keys > "$TEST_TEMP_DIR/keys"
  printf '#!/usr/bin/env bash\ncat "%s"\n' "$TEST_TEMP_DIR/keys" > "$TEST_TEMP_DIR/bin/ssh-keyscan"
  chmod +x "$TEST_TEMP_DIR/bin/ssh-keyscan"
  export PATH="$TEST_TEMP_DIR/bin:$PATH" GAS_SCAN_CACHE_TTL=0
  local repo="$HOME/workspace/personal/demo"
  mkdir -p "$repo" "$HOME/workspace/work"
  git init -q "$repo"
  git -C "$repo" remote add origin https://github.com/octo/demo.git
  git -C "$repo" config user.email wrong@example.com
  cd "$repo"

  no_color_gas "" 0 help
  no_color_gas "" 0 version
  no_color_gas "" 2 no-such-command
  no_color_gas "" 1 apply
  # The answers, no second account, apply now, generate the key, key added.
  no_color_gas $'personal\n\n\n\n\nPat Doe\npat@personal.example\nn\ny\ny\n\n' 0 init
  [[ "$output" == *"Quick reference"* ]]
  no_color_gas $'work\n\n\n\n\nPat Work\npat@work.example\ny\n\nn\n' 0 add
  [[ "$output" == *"added successfully"* ]]
  no_color_gas "" 0 list
  no_color_gas "" 0 current
  no_color_gas "" 0 validate --no-prompt
  no_color_gas "" 0 apply --yes
  no_color_gas "" 1 audit
  no_color_gas "" 1 audit --fix
  no_color_gas "" 0 apply work
  no_color_gas "" 1 apply nobody
  # Remove, reapply, then drop the stale SSH alias and workspace.
  no_color_gas $'y\ny\ny\ny\n' 0 remove work
  no_color_gas "" 1 remove work
}
