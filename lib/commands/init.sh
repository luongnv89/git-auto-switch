#!/usr/bin/env bash
# Initialize git-auto-switch configuration

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

# Cleanup handler for Ctrl+C during init
_init_cleanup() {
  echo
  local account_count
  account_count=$(get_account_count)

  if [[ $account_count -gt 0 ]]; then
    log_warn "Interrupted! Saving $account_count account(s) configured so far..."
    save_state
    log_success "Progress saved to: $CONFIG_FILE"
    log_hint "run 'gas add' to add more accounts, or 'gas apply' to apply the configuration"
  else
    log_warn "Interrupted! No accounts were configured."
    log_hint "run 'gas init' to start again"
  fi

  # Remove trap and exit
  trap - INT
  exit 130
}

cmd_init() {
  parse_flags init "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then return 0; fi
  # Check if already initialized
  if [[ -f "$CONFIG_FILE" ]]; then
    log_warn "Configuration already exists at $CONFIG_FILE"
    read -rp "Do you want to reinitialize? This will overwrite existing config. [y/N] " confirm
    if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
      log_info "Initialization cancelled"
      return 0
    fi
  fi

  print_box "Git Auto Switch - Initial Setup" \
    "This wizard will help you configure multiple GitHub accounts" \
    "with automatic identity switching based on workspace folders." \
    --section "" "Tip: Press Ctrl+C anytime to save progress and quit."

  # Initialize empty state
  init_state

  # Set up interrupt handler
  trap '_init_cleanup' INT

  # Prompt for first account (required)
  log_info "Let's set up your first account"

  while true; do
    if prompt_account_info; then
      # Add account to state and save immediately
      add_account "$ACCOUNT_JSON"
      save_state
      break
    else
      # User aborted - ask if they want to try again or quit
      echo
      read -rp "Would you like to try again? [Y/n] " retry
      if [[ "$retry" == "n" || "$retry" == "N" ]]; then
        log_error "At least one account is required. Initialization cancelled."
        log_hint "run 'gas init' to start again"
        trap - INT
        return 1
      fi
    fi
  done

  # Ask if user wants to add more accounts
  while true; do
    echo
    read -rp "Would you like to add another account? [y/N] " add_more
    if [[ "$add_more" != "y" && "$add_more" != "Y" ]]; then
      break
    fi

    if prompt_account_info; then
      # Add account to state and save immediately
      add_account "$ACCOUNT_JSON"
      save_state
    fi
    # If aborted, just continue the loop (user can add another or exit)
  done

  # Remove interrupt handler - we're in the final phase
  trap - INT

  _init_set_default_account

  # Save final state
  save_state

  # Ask to apply configuration
  echo
  read -rp "Apply configuration now? [Y/n] " apply_now
  if [[ "$apply_now" != "n" && "$apply_now" != "N" ]]; then
    cmd_apply
  fi

  print_summary init
}

# _init_set_default_account — cmd_init's default-account selection (issue
# #112), moved verbatim so the wizard function stays under the line budget.
_init_set_default_account() {
  # Set default account
  local account_count
  account_count=$(get_account_count)

  if [[ $account_count -gt 1 ]]; then
    echo
    log_info "Select default account (used outside workspaces):"
    local ids=()
    while IFS= read -r id; do
      ids+=("$id")
    done < <(list_account_ids)

    select default_id in "${ids[@]}"; do
      if [[ -n "$default_id" ]]; then
        local account
        account=$(get_account "$default_id")
        set_default_git_identity "$account"
        break
      fi
    done
  elif [[ $account_count -eq 1 ]]; then
    local account
    account=$(get_account_by_index 0)
    set_default_git_identity "$account"
  fi
}
