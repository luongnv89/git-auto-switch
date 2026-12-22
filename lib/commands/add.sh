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
    die "Not initialized" "run 'gas init' first"
  fi

  local wizard_status add_another

  # Loop to allow adding multiple accounts
  while true; do
    print_box "Add New Account" \
      "The account is saved and applied once every question is answered."

    # Prompt for account info
    wizard_status=0
    prompt_account_info || wizard_status=$?
    if [[ $wizard_status -eq 2 ]]; then
      die "Input ended before every question was answered; the account was not saved" \
        "run 'gas add' to start again"
    elif [[ $wizard_status -ne 0 ]]; then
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
    log_success "Account '$ACCOUNT_NAME' has been validated and added successfully!"

    # Ask if user wants to add another account
    echo
    prompt_line add_another "Would you like to add another account? [y/N] " ||
      die "Input ended before the last question was answered" \
        "account '$ACCOUNT_NAME' is saved and applied; run 'gas list' to see it"
    if [[ "$add_another" != "y" && "$add_another" != "Y" ]]; then
      break
    fi
  done
}
