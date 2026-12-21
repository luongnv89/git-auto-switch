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

  local current_dir
  current_dir=$(pwd)

  # Find matching account by checking if current dir is inside any workspace.
  # Routes through find_account_index_by_workspace so this match uses the same
  # canonicalizer (expand_path) as apply/audit/validate.
  local account_index
  account_index=$(find_account_index_by_workspace "$current_dir")

  if [[ -z "$account_index" ]]; then
    echo
    log_warn "No account configured for this directory"
    echo "  Current directory: $current_dir"
    echo
    echo "This directory is not inside any configured workspace."
    echo "Default global Git identity will be used."
    echo

    # Show global git config
    local global_name global_email
    global_name=$(git config --global user.name 2>/dev/null || echo "<not set>")
    global_email=$(git config --global user.email 2>/dev/null || echo "<not set>")
    echo "Global Git identity:"
    echo "  Name:  $global_name"
    echo "  Email: $global_email"
    return 1
  fi

  # Reuse the load-time projection when possible (F-PERF-004).
  read_account_fields "$account_index"
  local id="$ACCT_ID" name="$ACCT_NAME" ssh_alias="$ACCT_SSH_ALIAS" git_name="$ACCT_GIT_NAME" git_email="$ACCT_GIT_EMAIL"

  echo
  echo "========================================"
  echo "  Current Account: $name"
  echo "========================================"
  echo
  echo "  Account ID:  $id"
  echo "  Git Name:    $git_name"
  echo "  Git Email:   $git_email"
  echo "  SSH Alias:   $ssh_alias"
  echo
  echo "  Directory:   $current_dir"
  echo

  # Show workspaces for this account
  echo "  Workspaces:"
  local workspaces_count=${#ACCT_WORKSPACES[@]}
  for ((i=0; i<workspaces_count; i++)); do
    local ws="${ACCT_WORKSPACES[$i]}"
    echo "    - $ws"
  done
  echo

  # Verify actual git config in current directory (only if inside a git repo)
  if git rev-parse --git-dir >/dev/null 2>&1; then
    local has_issues=false

    # Check email configuration
    local actual_email
    actual_email=$(git config user.email 2>/dev/null || echo "")
    if [[ -n "$actual_email" && "$actual_email" != "$git_email" ]]; then
      echo -e "${YELLOW}⚠${NC} Git email mismatch detected!"
      echo "    Expected: $git_email"
      echo "    Actual:   $actual_email"
      echo
      has_issues=true
    fi

    # Check remote URL (should use SSH alias, not github.com directly). Same
    # exact-host match as _audit_check_remote: an alias that only appears inside
    # another host or in the path is not this account's remote.
    local origin_url
    origin_url=$(git remote get-url origin 2>/dev/null || echo "")
    if [[ "$origin_url" == *"github.com"* && "$origin_url" != "git@$ssh_alias:"* && "$origin_url" != "ssh://git@$ssh_alias/"* ]]; then
      echo -e "${YELLOW}⚠${NC} Remote URL uses github.com instead of SSH alias!"
      echo "    Expected host: $ssh_alias"
      echo "    Actual URL:    $origin_url"
      echo
      has_issues=true
    fi

    if [[ "$has_issues" == true ]]; then
      echo "Run 'gas audit --fix' to fix these issues."
    fi
  fi
}
