#!/usr/bin/env bash
# Validate configuration

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

cmd_validate() {
  parse_flags validate "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  # Check if initialized
  if ! load_state; then
    die "Not initialized. Run 'git-auto-switch init' first."
  fi

  print_summary banner "Configuration Validation"

  # Counters the per-account step increments (issue #112): named globals
  # reset per invocation, the same collector pattern as GAS_REMOVED_*.
  GAS_VALIDATE_ERRORS=0
  GAS_VALIDATE_WARNINGS=0

  # Validate state structure
  log_info "Validating state file..."
  if validate_state; then
    log_success "State file is valid"
  else
    log_error "State file has errors"
    ((GAS_VALIDATE_ERRORS++)) || true
  fi

  local account_count
  account_count=$(get_account_count)

  if [[ $account_count -eq 0 ]]; then
    log_warn "No accounts configured"
    ((GAS_VALIDATE_WARNINGS++)) || true
    echo
    echo "Validation complete: $GAS_VALIDATE_ERRORS errors, $GAS_VALIDATE_WARNINGS warnings"
    return 0
  fi

  # Validate each account
  for ((i=0; i<account_count; i++)); do
    _validate_account "$i"
  done

  # Check pre-commit hook
  echo
  log_info "Validating pre-commit hook..."
  if validate_hook; then
    log_success "Pre-commit hook is properly configured"
  else
    log_error "Pre-commit hook has issues"
    ((GAS_VALIDATE_ERRORS++)) || true
  fi

  print_summary validate "$GAS_VALIDATE_ERRORS" "$GAS_VALIDATE_WARNINGS"
}

# _validate_account <index> — one account's validation step (issue #112): the
# per-account body of cmd_validate's loop, moved verbatim. Errors and warnings
# accumulate in the GAS_VALIDATE_* globals cmd_validate resets per invocation.
_validate_account() {
  local i="$1"

  # Single jq projection: all fields + workspaces in one call (F-PERF-003)
  read_account_fields "$i"
  local id="$ACCT_ID" name="$ACCT_NAME" ssh_alias="$ACCT_SSH_ALIAS" ssh_key_path="$ACCT_SSH_KEY_PATH"

  echo
  log_info "Validating account: $name ($id)"

  # Check SSH key exists
  local expanded_key
  expanded_key=$(expand_path "$ssh_key_path")
  if [[ -f "$expanded_key" ]]; then
    log_success "SSH key exists: $expanded_key"
  else
    log_error "SSH key missing: $expanded_key"
    ((GAS_VALIDATE_ERRORS++)) || true
  fi

  # Check SSH config entry
  if _validate_ssh_host_entry "$ssh_alias"; then
    log_success "SSH config entry exists for $ssh_alias"
  else
    log_error "SSH config entry missing for $ssh_alias"
    ((GAS_VALIDATE_ERRORS++)) || true
  fi

  # Check per-account gitconfig
  local git_config_file="$HOME/.gitconfig-$id"
  if [[ -f "$git_config_file" ]]; then
    log_success "Git config file exists: $git_config_file"
  else
    log_error "Git config file missing: $git_config_file"
    ((GAS_VALIDATE_ERRORS++)) || true
  fi

  # Check all workspaces for this account
  local workspaces_count=${#ACCT_WORKSPACES[@]}
  for ((j=0; j<workspaces_count; j++)); do
    local workspace="${ACCT_WORKSPACES[$j]}"

    # Check workspace directory
    local expanded_workspace
    expanded_workspace=$(expand_path "$workspace")
    if [[ -d "$expanded_workspace" ]]; then
      log_success "Workspace exists: $expanded_workspace"
    else
      log_warn "Workspace does not exist: $expanded_workspace"
      ((GAS_VALIDATE_WARNINGS++)) || true
    fi

    # Check includeIf entry
    if grep -q "gitdir:${expanded_workspace}/" "$GIT_CONFIG" 2>/dev/null; then
      log_success "Git includeIf entry exists for $workspace"
    else
      log_error "Git includeIf entry missing for $workspace"
      ((GAS_VALIDATE_ERRORS++)) || true
    fi
  done

  # Test SSH connection (optional, network dependent). Only prompt on an
  # interactive terminal: a non-TTY stdin (CI, scripts, </dev/null) skips
  # the test deterministically unless --check-ssh/--yes opts in.
  local test_ssh=""
  if [[ "${GAS_VALIDATE_CHECK_SSH:-false}" == true || "${GAS_VALIDATE_ASSUME_YES:-false}" == true ]]; then
    test_ssh="y"
  elif [[ "${GAS_VALIDATE_NO_PROMPT:-false}" == true ]] || [[ ! -t 0 ]]; then
    log_info "Skipping SSH connection test for $name (non-interactive; pass --check-ssh to run it)"
  else
    read -rp "  Test SSH connection for $name? [y/N] " test_ssh
  fi
  if [[ "$test_ssh" == "y" || "$test_ssh" == "Y" ]]; then
    # Fetch the full account JSON only when the user opts into the SSH test
    local account
    account=$(get_account_by_index "$i")
    if validate_ssh_connection "$account"; then
      log_success "SSH connection successful"
    else
      log_error "SSH connection failed"
      ((GAS_VALIDATE_ERRORS++)) || true
    fi
  fi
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
