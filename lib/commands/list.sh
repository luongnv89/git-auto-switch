#!/usr/bin/env bash
# List all configured accounts

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

cmd_list() {
  parse_flags list "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  # Check if initialized
  if ! load_state; then
    die "Not initialized. Run 'git-auto-switch init' first."
  fi

  if [[ "$GAS_JSON" == true ]]; then
    # -M: jq would color its output on a terminal.
    echo "$STATE_JSON" | jq -M "{accounts: [.accounts[] | $GAS_ACCOUNT_JSON]}"
    return 0
  fi

  local account_count
  account_count=$(get_account_count)

  if [[ $account_count -eq 0 ]]; then
    # On stderr: a pipe gets zero records, not a sentence.
    log_warn "No accounts configured"
    log_hint "run 'gas add' to add an account"
    return 0
  fi

  if style_is_boxed; then
    _list_boxed "$account_count"
  else
    _list_plain "$account_count"
  fi
}

# _list_boxed <account_count> — the accounts table for a terminal.
_list_boxed() {
  local account_count="$1" i workspaces workspace_count=0
  render_table_begin
  render_table_column "id" 1
  render_table_column "name" 1
  render_table_column "email" 2
  render_table_column "ssh alias" 3
  render_table_column "workspaces" 4
  render_table_column "git name" 5
  for ((i=0; i<account_count; i++)); do
    # Reuse the load-time projection when possible (F-PERF-004).
    read_account_fields "$i"
    _list_join_workspaces ", "
    render_table_row "$ACCT_ID" "$ACCT_NAME" "$ACCT_GIT_EMAIL" \
      "$ACCT_SSH_ALIAS" "$workspaces" "$ACCT_GIT_NAME"
    workspace_count=$((workspace_count + ${#ACCT_WORKSPACES[@]}))
  done
  render_box_top "accounts"
  render_table
  render_box_bottom "$(count_label "$account_count" account)" \
    "$(count_label "$workspace_count" workspace)"
}

# _list_plain <account_count> — one tab-separated record per account for a
# pipe. The field order is a contract for scripts (issue #216).
_list_plain() {
  local account_count="$1" i workspaces
  for ((i=0; i<account_count; i++)); do
    read_account_fields "$i"
    _list_join_workspaces ","
    render_plain_row "$ACCT_ID" "$ACCT_NAME" "$ACCT_GIT_NAME" \
      "$ACCT_GIT_EMAIL" "$ACCT_SSH_ALIAS" "$workspaces"
  done
}

# _list_join_workspaces <separator> — sets the caller's `workspaces` to the
# joined ACCT_WORKSPACES.
_list_join_workspaces() {
  local j
  workspaces=""
  for ((j=0; j<${#ACCT_WORKSPACES[@]}; j++)); do
    workspaces+="${workspaces:+$1}${ACCT_WORKSPACES[$j]}"
  done
}
