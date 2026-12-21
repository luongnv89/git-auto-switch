#!/usr/bin/env bash
# Add a new account

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

cmd_add() {
  parse_flags add "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  # Check if initialized
  if ! load_state; then
    die "Not initialized. Run 'git-auto-switch init' first."
  fi

  # Loop to allow adding multiple accounts
  while true; do
    echo
    echo "========================================"
    echo "  Add New Account"
    echo "========================================"
    echo

    # Prompt for account info
    if ! prompt_account_info; then
      log_info "Account addition cancelled."
      return 0
    fi

    # Add account to state
    add_account "$ACCOUNT_JSON"

    # Save state
    save_state

    # Apply configuration automatically
    echo
    log_info "Applying configuration..."
    cmd_apply

    # Show success message
    echo
    echo "========================================"
    log_success "Account '$ACCOUNT_NAME' has been validated and added successfully!"
    echo "========================================"

    # Ask if user wants to add another account
    echo
    read -rp "Would you like to add another account? [y/N] " add_another
    if [[ "$add_another" != "y" && "$add_another" != "Y" ]]; then
      break
    fi
  done
}
