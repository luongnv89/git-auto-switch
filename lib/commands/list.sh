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

  local account_count
  account_count=$(get_account_count)

  if [[ $account_count -eq 0 ]]; then
    log_info "No accounts configured"
    echo "Run 'git-auto-switch add' to add an account"
    return 0
  fi

  echo
  echo "Configured accounts ($account_count):"
  echo

  # Print accounts with details
  for ((i=0; i<account_count; i++)); do
    # Reuse the load-time projection when possible (F-PERF-004).
    read_account_fields "$i"
    local id="$ACCT_ID" name="$ACCT_NAME" git_name="$ACCT_GIT_NAME" git_email="$ACCT_GIT_EMAIL" ssh_alias="$ACCT_SSH_ALIAS"

    echo "[$id] $name"
    echo "  Git:    $git_name <$git_email>"
    echo "  SSH:    $ssh_alias"
    echo "  Workspaces:"

    local workspaces_count=${#ACCT_WORKSPACES[@]}
    for ((j=0; j<workspaces_count; j++)); do
      local workspace="${ACCT_WORKSPACES[$j]}"
      echo "    - $workspace"
    done
    echo
  done
}
