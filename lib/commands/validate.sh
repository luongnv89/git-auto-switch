#!/usr/bin/env bash
# Validate configuration

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

# Field and record separators for lists of checks. load_state refuses control
# characters in paths, ids and aliases, and _validate_message drops these two.
GAS_VALIDATE_FS=$'\x1f'
GAS_VALIDATE_RS=$'\x1e'

cmd_validate() {
  parse_flags validate "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  # Check if initialized
  if ! load_state; then
    die "Not initialized. Run 'git-auto-switch init' first."
  fi

  # The checks, one entry per list; the two counts always match them.
  GAS_VALIDATE_SECTION=() GAS_VALIDATE_STATUS=()
  GAS_VALIDATE_CHECK=() GAS_VALIDATE_DETAIL=()
  GAS_VALIDATE_ERRORS=0
  GAS_VALIDATE_WARNINGS=0

  _validate_run state "gas config" "$CONFIG_FILE" validate_state

  local account_count i
  account_count=$(get_account_count)
  if [[ $account_count -eq 0 ]]; then
    # Nothing has been applied yet, so the hook is not checked either.
    _validate_add state warning "accounts" "No accounts configured; run 'gas add' to add one"
  else
    for ((i=0; i<account_count; i++)); do
      _validate_account "$i"
    done
    _validate_run hook "pre-commit" "$HOOKS_DIR/pre-commit" validate_hook
  fi

  if [[ "$GAS_JSON" == true ]]; then
    _validate_json
    return $((GAS_VALIDATE_ERRORS > 0))
  fi
  if style_is_boxed; then
    _validate_boxed
  else
    _validate_plain
  fi
  print_summary validate "$GAS_VALIDATE_ERRORS" "$GAS_VALIDATE_WARNINGS"
}

# _validate_add <section> <ok|warning|error|skipped> <check> <detail> — records
# one check. A skipped check is neither an error nor a warning.
_validate_add() {
  local n=${#GAS_VALIDATE_STATUS[@]}
  GAS_VALIDATE_SECTION[n]="$1"
  GAS_VALIDATE_STATUS[n]="$2"
  GAS_VALIDATE_CHECK[n]="$3"
  GAS_VALIDATE_DETAIL[n]="$4"
  case "$2" in
    error) GAS_VALIDATE_ERRORS=$((GAS_VALIDATE_ERRORS + 1)) ;;
    warning) GAS_VALIDATE_WARNINGS=$((GAS_VALIDATE_WARNINGS + 1)) ;;
  esac
}

# _validate_run <section> <check> <ok detail> <command> [args...] — runs a
# command that reports through log_*, and records one check per error and
# warning it logs. When it succeeds, that is an ok check too, with the message
# it logged as a success or else the ok detail.
_validate_run() {
  local section="$1" check="$2" ok_detail="$3" out record rc=0
  shift 3
  out="$(_validate_capture "$@")" || rc=$?
  if [[ $rc -eq 0 && "$out" != *"ok$GAS_VALIDATE_FS"* ]]; then
    out="ok$GAS_VALIDATE_FS$ok_detail$GAS_VALIDATE_RS$out"
  elif [[ $rc -ne 0 && "$out" != *"error$GAS_VALIDATE_FS"* ]]; then
    out+="error${GAS_VALIDATE_FS}failed with status $rc$GAS_VALIDATE_RS"
  fi
  while IFS= read -r -d "$GAS_VALIDATE_RS" record; do
    _validate_add "$section" "${record%%"$GAS_VALIDATE_FS"*}" "$check" \
      "${record#*"$GAS_VALIDATE_FS"}"
  done <<< "$out"
}

# _validate_capture <command> [args...] — runs the command and prints its log
# messages as records for _validate_run. Only call it in a $(...), which keeps
# the replaced log functions away from the rest of gas.
# shellcheck disable=SC2329  # the command calls them
_validate_capture() {
  log_success() { _validate_message ok "$*"; }
  log_warn() { _validate_message warning "$*"; }
  log_error() { _validate_message error "$*"; }
  # Progress, for example of an SSH test that takes seconds.
  log_info() { _log_line 2 accent "$(style_glyph info)" "" "$*"; }
  "$@"
}

# _validate_message <status> <message> — one record, with the message on one
# line. Unquoted: Bash 3.2 does not expand $'...' inside double quotes.
_validate_message() {
  local message=${2//[$'\r\x1e\x1f']/}
  message=${message//$'\n'/ }
  printf '%s' "$1$GAS_VALIDATE_FS$message$GAS_VALIDATE_RS"
}

# _validate_account <index> — records the checks of one account (issue #112).
_validate_account() {
  # Single jq projection: all fields + workspaces in one call (F-PERF-003)
  read_account_fields "$1"
  local section="account:$ACCT_ID" j path

  path=$(expand_path "$ACCT_SSH_KEY_PATH")
  if [[ -f "$path" ]]; then
    _validate_add "$section" ok "ssh key" "$path"
  else
    _validate_add "$section" error "ssh key" "missing: $path"
  fi

  if _validate_ssh_host_entry "$ACCT_SSH_ALIAS"; then
    _validate_add "$section" ok "ssh config" "Host $ACCT_SSH_ALIAS"
  else
    _validate_add "$section" error "ssh config" "no Host $ACCT_SSH_ALIAS entry in $SSH_CONFIG"
  fi

  path="$HOME/.gitconfig-$ACCT_ID"
  if [[ -f "$path" ]]; then
    _validate_add "$section" ok "git config" "$path"
  else
    _validate_add "$section" error "git config" "missing: $path"
  fi

  for ((j=0; j<${#ACCT_WORKSPACES[@]}; j++)); do
    path=$(expand_path "${ACCT_WORKSPACES[$j]}")
    if [[ -d "$path" ]]; then
      _validate_add "$section" ok "workspace" "$path"
    else
      _validate_add "$section" warning "workspace" "missing: $path"
    fi
    if grep -qF "gitdir:${path}/" "$GIT_CONFIG" 2>/dev/null; then
      _validate_add "$section" ok "includeIf" "gitdir:$path/"
    else
      _validate_add "$section" error "includeIf" "no gitdir:$path/ entry in $GIT_CONFIG"
    fi
  done

  _validate_ssh_test "$1" "$section"
}

# _validate_ssh_test <index> <section> — the optional, network dependent SSH
# test. Asks only on an interactive terminal: a non-TTY stdin (CI, scripts,
# </dev/null) or --json skips the test unless --check-ssh/--yes opts in.
_validate_ssh_test() {
  local test_ssh="" account
  if [[ "${GAS_VALIDATE_CHECK_SSH:-false}" == true || "${GAS_VALIDATE_ASSUME_YES:-false}" == true ]]; then
    test_ssh="y"
  elif [[ "${GAS_VALIDATE_NO_PROMPT:-false}" != true && "$GAS_JSON" != true && -t 0 ]]; then
    # Ctrl-D is a "no": the checks are only printed after the last question.
    read -rp "  Test SSH connection for $ACCT_NAME? [y/N] " test_ssh || echo >&2
  fi
  if [[ "$test_ssh" != "y" && "$test_ssh" != "Y" ]]; then
    _validate_add "$2" skipped "ssh connection" "not tested; pass --check-ssh to test it"
    return 0
  fi
  # Fetch the full account JSON only when the user opts into the SSH test
  account=$(get_account_by_index "$1")
  _validate_run "$2" "ssh connection" "connected" validate_ssh_connection "$account"
}

# _validate_boxed — one table with a section per account, for a terminal.
_validate_boxed() {
  local n section="" detail details=() GAS_R_HIDDEN=""
  render_table_begin
  render_table_column "status" 1 status
  render_table_column "check" 1
  render_table_column "detail" 2
  for ((n=0; n<${#GAS_VALIDATE_STATUS[@]}; n++)); do
    if [[ "${GAS_VALIDATE_SECTION[$n]}" != "$section" ]]; then
      section="${GAS_VALIDATE_SECTION[$n]}"
      render_table_section "$section"
    fi
    _validate_short_paths "${GAS_VALIDATE_DETAIL[$n]}"
    details[n]="$detail"
    render_table_row "${GAS_VALIDATE_STATUS[$n]}" "${GAS_VALIDATE_CHECK[$n]}" "$detail"
  done
  render_box_top "configuration validation"
  render_table
  # A problem is never without its detail, also when the column did not fit.
  if [[ -n "$GAS_R_HIDDEN" && $((GAS_VALIDATE_ERRORS + GAS_VALIDATE_WARNINGS)) -gt 0 ]]; then
    render_box_divider "problems"
    for ((n=0; n<${#GAS_VALIDATE_STATUS[@]}; n++)); do
      case "${GAS_VALIDATE_STATUS[$n]}" in
        warning|error)
          render_box_line "${GAS_VALIDATE_SECTION[$n]} ${GAS_VALIDATE_CHECK[$n]}: ${details[$n]}"
          ;;
      esac
    done
  fi
  render_box_bottom "$(count_label "$GAS_VALIDATE_ERRORS" error)" \
    "$(count_label "$GAS_VALIDATE_WARNINGS" warning)"
}

# _validate_short_paths <text> — sets the caller's `detail` to the text with ~
# for the home directory, where a path starts: at the start of the text, or
# after a space or a colon.
_validate_short_paths() {
  local before from to
  detail=" $1"
  for before in " " ":"; do
    from="$before$HOME/" to="$before~/"
    detail=${detail//"$from"/"$to"}
  done
  detail="${detail# }"
}

# _validate_plain — one tab-separated record per check for a pipe. The field
# order is a contract for scripts (issue #219).
_validate_plain() {
  local n
  for ((n=0; n<${#GAS_VALIDATE_STATUS[@]}; n++)); do
    render_plain_row "${GAS_VALIDATE_SECTION[$n]}" "${GAS_VALIDATE_STATUS[$n]}" \
      "${GAS_VALIDATE_CHECK[$n]}" "${GAS_VALIDATE_DETAIL[$n]}"
  done
}

# _validate_json — prints {checks[{section,status,check,detail}],errors,
# warnings}, with one jq call for all checks.
_validate_json() {
  local n value
  for ((n=0; n<${#GAS_VALIDATE_STATUS[@]}; n++)); do
    for value in "${GAS_VALIDATE_SECTION[$n]}" "${GAS_VALIDATE_STATUS[$n]}" \
      "${GAS_VALIDATE_CHECK[$n]}" "${GAS_VALIDATE_DETAIL[$n]}"; do
      printf '%s' "$value$GAS_VALIDATE_FS"
    done
    printf '%s' "$GAS_VALIDATE_RS"
  done | jq -RsM '
    [split("\u001e")[] | select(. != "") | split("\u001f")
      | {section: .[0], status: .[1], check: .[2], detail: .[3]}]
    | {checks: ., errors: map(select(.status == "error")) | length,
        warnings: map(select(.status == "warning")) | length}
  '
}

# _validate_ssh_host_entry <ssh_alias> — true when a Host line in the SSH
# config names the alias as one of its patterns. Whole words are compared as
# plain text, so "Host gh-a2" does not stand in for gh-a; blanks, tabs,
# indentation and further patterns on the line are fine, and a comment is not
# an entry. ENVIRON keeps the alias literal, unlike a -v assignment, and the
# appended "" forces a string comparison.
_validate_ssh_host_entry() {
  GAS_VALIDATE_ALIAS="$1" LC_ALL=C awk '
    { sub(/\r$/, "") }
    tolower($1) == "host" {
      for (i = 2; i <= NF && $i !~ /^#/; i++) {
        if ($i "" == ENVIRON["GAS_VALIDATE_ALIAS"] "") { found = 1; exit }
      }
    }
    END { exit !found }
  ' "$SSH_CONFIG" 2>/dev/null
}
