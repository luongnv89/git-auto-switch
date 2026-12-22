#!/usr/bin/env bash
# Show current active account based on working directory

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

cmd_current() {
  parse_flags current "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  # Check if initialized
  if ! load_state; then
    die "Not initialized. Run 'git-auto-switch init' first."
  fi

  local current_dir match index="" workspace="" status=ok
  current_dir=$(pwd)
  GAS_CURRENT_KIND=() GAS_CURRENT_EXPECTED=() GAS_CURRENT_ACTUAL=()

  # Goes through the same canonicalizer (expand_path) as apply/audit/validate.
  match=$(find_workspace_match "$current_dir")
  if [[ -n "$match" ]]; then
    index="${match%%$'\t'*}"
    workspace="${match#*$'\t'}"
    # Reuse the load-time projection when possible (F-PERF-004).
    read_account_fields "$index"
    _current_check_repo
  fi
  if [[ -z "$index" || ${#GAS_CURRENT_KIND[@]} -gt 0 ]]; then
    status=warning
  fi

  local global_name global_email
  global_name=$(git config --global user.name 2>/dev/null || true)
  global_email=$(git config --global user.email 2>/dev/null || true)

  if [[ "$GAS_JSON" == true ]]; then
    _current_json
  else
    if [[ -z "$index" ]]; then
      if [[ $(get_account_count) -eq 0 ]]; then
        log_warn "No accounts configured: the global Git identity applies"
        log_hint "run 'gas add' to add an account"
      else
        log_warn "No account configured for this directory: the global Git identity applies"
      fi
    fi
    if style_is_boxed; then
      _current_boxed
    else
      _current_plain
    fi
    if [[ ${#GAS_CURRENT_KIND[@]} -gt 0 ]]; then
      log_hint "$GAS_CURRENT_HINT"
    fi
  fi
  [[ -n "$index" ]]
}

# The helpers below read the locals of cmd_current (current_dir, index,
# workspace, status, global_name, global_email), the ACCT_* fields of the
# matched account and the GAS_CURRENT_* issue lists.

# _current_check_repo — compares the repository in the current directory, if
# there is one, with the matched account by the same rules as `gas audit`.
# GAS_CURRENT_HINT = how to repair what it found.
_current_check_repo() {
  local email origin_url
  GAS_CURRENT_HINT="run 'gas audit --fix' to fix these issues"
  if ! git rev-parse --git-dir >/dev/null 2>&1; then
    return 0
  fi
  email=$(git config user.email 2>/dev/null || true)
  if [[ "$email" != "$ACCT_GIT_EMAIL" ]]; then
    _current_add_issue email "$ACCT_GIT_EMAIL" "$email"
    if [[ -z "$(git config --local user.email 2>/dev/null || true)" ]]; then
      # audit --fix only removes a local email. Without one, the account's
      # includeIf is not in effect, and apply writes it.
      GAS_CURRENT_HINT="run 'gas apply' to fix these issues"
    fi
  fi
  origin_url=$(git remote get-url origin 2>/dev/null || true)
  if ! remote_fits_account "$origin_url" "$ACCT_SSH_ALIAS"; then
    _current_add_issue remote "$ACCT_SSH_ALIAS" "$origin_url"
  fi
  # Still reported, because commits here use this identity, but neither
  # command touches the repository.
  if repo_is_excluded "$(git rev-parse --show-toplevel 2>/dev/null || true)"; then
    GAS_CURRENT_HINT="this repository has a .gas-exclude file, so fix it by hand"
  fi
}

# _current_add_issue <kind> <expected> <actual>
_current_add_issue() {
  local n=${#GAS_CURRENT_KIND[@]}
  GAS_CURRENT_KIND[n]="$1"
  GAS_CURRENT_EXPECTED[n]="$2"
  GAS_CURRENT_ACTUAL[n]="$3"
}

# _current_json — prints {directory, account|null, global{name,email},
# issues[{kind,expected,actual}]}. A Git value that is not set is null.
_current_json() {
  local i issues="[]"
  for ((i=0; i<${#GAS_CURRENT_KIND[@]}; i++)); do
    issues=$(echo "$issues" | jq -c --arg kind "${GAS_CURRENT_KIND[$i]}" \
      --arg expected "${GAS_CURRENT_EXPECTED[$i]}" \
      --arg actual "${GAS_CURRENT_ACTUAL[$i]}" \
      '. + [{$kind, $expected, actual: (if $actual == "" then null else $actual end)}]')
  done
  # -M: jq would color its output on a terminal.
  echo "$STATE_JSON" | jq -M --argjson index "${index:-null}" \
    --arg directory "$current_dir" --arg workspace "$workspace" \
    --arg name "$global_name" --arg email "$global_email" \
    --argjson issues "$issues" "
    def set_or_null: if . == \"\" then null else . end;
    {
      directory: \$directory,
      account: (if \$index == null then null
        else (.accounts[\$index] | $GAS_ACCOUNT_JSON + {workspace: \$workspace}) end),
      global: {name: (\$name | set_or_null), email: (\$email | set_or_null)},
      issues: \$issues
    }"
}

# _current_boxed — one stacked record in a box, for a terminal.
_current_boxed() {
  local i values=()
  render_table_begin
  if [[ -n "$index" ]]; then
    _current_field "id" "$ACCT_ID"
    _current_field "name" "$ACCT_NAME"
  fi
  _current_field "status" "$status" status
  if [[ -n "$index" ]]; then
    _current_field "git" "$ACCT_GIT_NAME <$ACCT_GIT_EMAIL>"
    _current_field "ssh" "$ACCT_SSH_ALIAS"
  else
    _current_field "global name" "${global_name:-<not set>}"
    _current_field "global email" "${global_email:-<not set>}"
  fi
  _current_field "dir" "$current_dir"
  if [[ -n "$index" ]]; then
    _current_field "workspace" "$workspace"
  fi
  for ((i=0; i<${#GAS_CURRENT_KIND[@]}; i++)); do
    _current_field "${GAS_CURRENT_KIND[$i]}" \
      "expected ${GAS_CURRENT_EXPECTED[$i]}, actual ${GAS_CURRENT_ACTUAL[$i]:-<not set>}"
  done
  render_table_row "${values[@]}"
  render_box_top "current account"
  render_table stacked
  render_box_bottom
}

# _current_field <header> <value> [status] — adds one field to the record.
_current_field() {
  render_table_column "$1" 1 "${3:-}"
  values[${#values[@]}]="$2"
}

# _current_plain — one "field<TAB>value" line per field for a pipe, and one
# "issue<TAB>kind<TAB>expected<TAB>actual" line per issue. The names are a
# contract for scripts (issue #217).
_current_plain() {
  local i
  if [[ -n "$index" ]]; then
    render_plain_row id "$ACCT_ID"
    render_plain_row name "$ACCT_NAME"
  fi
  render_plain_row status "$status"
  if [[ -n "$index" ]]; then
    render_plain_row git_name "$ACCT_GIT_NAME"
    render_plain_row git_email "$ACCT_GIT_EMAIL"
    render_plain_row ssh_alias "$ACCT_SSH_ALIAS"
  else
    render_plain_row global_name "$global_name"
    render_plain_row global_email "$global_email"
  fi
  render_plain_row directory "$current_dir"
  if [[ -n "$index" ]]; then
    render_plain_row workspace "$workspace"
  fi
  for ((i=0; i<${#GAS_CURRENT_KIND[@]}; i++)); do
    render_plain_row issue "${GAS_CURRENT_KIND[$i]}" \
      "${GAS_CURRENT_EXPECTED[$i]}" "${GAS_CURRENT_ACTUAL[$i]}"
  done
}
