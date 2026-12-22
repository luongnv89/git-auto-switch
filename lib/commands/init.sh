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

# _init_input_ended — stop because the input ended before the last question.
# Every finished account is already saved; the unfinished one never is.
_init_input_ended() {
  if [[ $(get_account_count) -gt 0 ]]; then
    die "Input ended before setup was complete; the finished accounts are saved in $CONFIG_FILE" \
      "run 'gas add' to add more accounts, or 'gas apply' to apply the configuration"
  fi
  die "Input ended before the first account was complete; nothing was saved" \
    "run 'gas init' to start again"
}

cmd_init() {
  parse_flags init "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then return 0; fi
  local confirm retry add_more apply_now wizard_status

  # Check if already initialized
  if [[ -f "$CONFIG_FILE" ]]; then
    log_warn "Configuration already exists at $CONFIG_FILE"
    prompt_line confirm "Do you want to reinitialize? This will overwrite existing config. [y/N] " ||
      die "Input ended before the question was answered; the configuration is unchanged" \
        "run 'gas init' to start again"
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
    wizard_status=0
    prompt_account_info || wizard_status=$?
    if [[ $wizard_status -eq 0 ]]; then
      # Add account to state and save immediately
      add_account "$ACCOUNT_JSON"
      save_state
      break
    elif [[ $wizard_status -eq 2 ]]; then
      _init_input_ended
    else
      # User aborted - ask if they want to try again or quit
      echo
      prompt_line retry "Would you like to try again? [Y/n] " || _init_input_ended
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
    prompt_line add_more "Would you like to add another account? [y/N] " || _init_input_ended
    if [[ "$add_more" != "y" && "$add_more" != "Y" ]]; then
      break
    fi

    wizard_status=0
    prompt_account_info || wizard_status=$?
    if [[ $wizard_status -eq 0 ]]; then
      # Add account to state and save immediately
      add_account "$ACCOUNT_JSON"
      save_state
    elif [[ $wizard_status -eq 2 ]]; then
      _init_input_ended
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
  prompt_line apply_now "Apply configuration now? [Y/n] " || _init_input_ended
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

    # At the end of input, select stops without a choice; its status then
    # differs between Bash versions, so test the choice.
    local default_id="" account
    select default_id in "${ids[@]}"; do
      if [[ -n "$default_id" ]]; then break; fi
    done || true
    if [[ -z "$default_id" ]]; then _init_input_ended; fi
    account=$(get_account "$default_id")
    set_default_git_identity "$account"
  elif [[ $account_count -eq 1 ]]; then
    local account
    account=$(get_account_by_index 0)
    set_default_git_identity "$account"
  fi
}
