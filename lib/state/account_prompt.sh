#!/usr/bin/env bash
# Interactive account prompts: collect the account fields, run the candidate
# checks, publish the validated ACCOUNT_* globals and wire the flow together
# in prompt_account_info, the only entry point called from outside this
# module family (lib/commands/add.sh, lib/commands/init.sh). Shares the
# in-progress answers through PROMPT_* globals with the fix menu in
# lib/state/account_fix_menu.sh.

# --- Interactive prompt helpers ---------------------------------------------
# prompt_account_info is split into single-responsibility helpers that share
# the in-progress answers through PROMPT_* globals — the same pattern the
# final ACCOUNT_* globals use. prompt_account_info (at the bottom) wires the
# helpers together and is the only entry point called from outside this file.
# A prompt helper returns 2 when the input ends (prompt_line) and every caller
# passes that on. The commands run the wizard with errexit off, so a dropped
# status would continue with empty answers.
# PROMPT_WORKSPACES_DEFAULTED, PROMPT_SSH_ALIAS_DEFAULTED and
# PROMPT_SSH_KEY_PATH_DEFAULTED are true while the first workspace, the alias
# or the key path is an accepted default. A flag, not a comparison with the
# default: a typed value can be equal to it, and a rename must keep that value.

# Prompt until a non-empty, valid account name is entered
prompt_account_name() {
  echo
  prompt_line PROMPT_NAME "Account name (e.g., personal, work): " || return
  while [[ -z "$PROMPT_NAME" ]] || ! validate_account_name "$PROMPT_NAME"; do
    log_warn "Invalid name. Use alphanumeric characters, dashes, or underscores."
    prompt_line PROMPT_NAME "Account name: " || return
  done
}

# prompt_workspace_ok <path> — can the account use this workspace folder? Warns
# with the reason if not.
prompt_workspace_ok() {
  if ! validate_workspace_path "$1"; then
    log_warn "Invalid workspace path (no quotes, backslashes or control characters)."
    return 1
  fi
  if ! check_new_workspace_path "$1"; then
    log_warn "$WORKSPACE_PROBLEM"
    log_hint "$WORKSPACE_HINT"
    return 1
  fi
}

# The default of each field, from the answers so far
default_prompt_workspace() { echo "$HOME/workspace/$PROMPT_NAME"; }
default_prompt_ssh_alias() { echo "gh-$PROMPT_NAME"; }
default_prompt_ssh_key() { echo "${PROMPT_WORKSPACES[0]}/.ssh/id_ed25519"; }

# Collect one or more workspace folders into the PROMPT_WORKSPACES array
prompt_account_workspaces() {
  local workspace_input default_workspace
  default_workspace=$(default_prompt_workspace)

  echo
  log_info "Add workspace folders for this account (you can add multiple)"
  while true; do
    prompt_line workspace_input "Workspace folder [$default_workspace]: " || return
    PROMPT_WORKSPACES_DEFAULTED=false
    if [[ -z "$workspace_input" ]]; then
      workspace_input="$default_workspace"
      PROMPT_WORKSPACES_DEFAULTED=true
    fi
    if prompt_workspace_ok "$workspace_input"; then
      break
    fi
  done
  PROMPT_WORKSPACES+=("$workspace_input")

  # Ask for additional workspaces
  while true; do
    prompt_line workspace_input "Add another workspace? (leave empty to continue): " || return
    if [[ -z "$workspace_input" ]]; then
      break
    fi
    if prompt_workspace_ok "$workspace_input"; then
      PROMPT_WORKSPACES+=("$workspace_input")
    fi
  done
}

# Prompt until a valid SSH alias is entered (default: gh-<name>)
prompt_account_ssh_alias() {
  local default_alias
  default_alias=$(default_prompt_ssh_alias)

  prompt_line PROMPT_SSH_ALIAS "SSH alias [$default_alias]: " || return
  PROMPT_SSH_ALIAS_DEFAULTED=false
  if [[ -z "$PROMPT_SSH_ALIAS" ]]; then
    PROMPT_SSH_ALIAS="$default_alias"
    PROMPT_SSH_ALIAS_DEFAULTED=true
  fi
  while ! validate_ssh_alias "$PROMPT_SSH_ALIAS"; do
    log_warn "Invalid SSH alias. Use alphanumeric characters, dashes, or underscores."
    prompt_line PROMPT_SSH_ALIAS "SSH alias: " || return
  done
}

# Prompt for the SSH key path (default: <first workspace>/.ssh/id_ed25519)
prompt_account_ssh_key() {
  local default_key
  default_key=$(default_prompt_ssh_key)

  prompt_line PROMPT_SSH_KEY_PATH "SSH key path [$default_key]: " || return
  PROMPT_SSH_KEY_PATH_DEFAULTED=false
  if [[ -z "$PROMPT_SSH_KEY_PATH" ]]; then
    PROMPT_SSH_KEY_PATH="$default_key"
    PROMPT_SSH_KEY_PATH_DEFAULTED=true
  fi
  while ! validate_key_path "$PROMPT_SSH_KEY_PATH"; do
    log_warn "Invalid key path (no control characters or shell metacharacters; spaces allowed)."
    prompt_line PROMPT_SSH_KEY_PATH "SSH key path: " || return
    PROMPT_SSH_KEY_PATH_DEFAULTED=false
  done
}

# Prompt for the git identity (name required, email validated)
prompt_account_git_identity() {
  prompt_line PROMPT_GIT_NAME "Git user.name: " || return
  while [[ -z "$PROMPT_GIT_NAME" ]]; do
    log_warn "Git name is required."
    prompt_line PROMPT_GIT_NAME "Git user.name: " || return
  done

  prompt_line PROMPT_GIT_EMAIL "Git user.email: " || return
  while [[ -z "$PROMPT_GIT_EMAIL" ]] || ! validate_email "$PROMPT_GIT_EMAIL"; do
    log_warn "Please enter a valid email address."
    prompt_line PROMPT_GIT_EMAIL "Git user.email: " || return
  done
}

# Collect every account field into the PROMPT_* globals
prompt_account_fields() {
  prompt_account_name || return
  prompt_account_workspaces || return
  prompt_account_ssh_alias || return
  prompt_account_ssh_key || return
  prompt_account_git_identity
}

# Render the numbered account summary the fix-menu options refer to
render_account_summary() {
  local ws_idx=0
  local ws

  echo
  echo "----------------------------------------"
  echo "  Account Summary"
  echo "----------------------------------------"
  echo "  1) Account name:   $PROMPT_NAME"
  echo "  2) Workspaces:"
  for ws in "${PROMPT_WORKSPACES[@]}"; do
    echo "       [$ws_idx] $ws"
    ws_idx=$((ws_idx + 1))
  done
  echo "  3) SSH alias:      $PROMPT_SSH_ALIAS"
  echo "  4) SSH key path:   $PROMPT_SSH_KEY_PATH"
  echo "  5) Git user.name:  $PROMPT_GIT_NAME"
  echo "  6) Git user.email: $PROMPT_GIT_EMAIL"
  echo "----------------------------------------"
}

# Warn for each collected workspace that does not exist yet
check_prompt_workspaces() {
  local ws expanded_ws

  for ws in "${PROMPT_WORKSPACES[@]}"; do
    expanded_ws=$(expand_path "$ws")
    if [[ -d "$expanded_ws" ]]; then
      log_success "Workspace exists: $expanded_ws"
    else
      log_warn "Workspace does not exist (will be created): $expanded_ws"
    fi
  done
}

# Check the SSH key exists and authenticates against GitHub.
# Returns 1 when the github.com host key cannot be verified or the key
# exists but authentication fails.
check_prompt_ssh_key() {
  local expanded_key ssh_output
  local ssh_auth_ok=false

  expanded_key=$(expand_path "$PROMPT_SSH_KEY_PATH")
  if [[ ! -f "$expanded_key" ]]; then
    log_warn "SSH key does not exist (will be generated): $expanded_key"
    return 0
  fi

  log_success "SSH key exists: $expanded_key"

  # Test SSH authentication with GitHub using this key — only on an
  # interactive terminal. The live check can block on passphrase or
  # host-key prompts, so a non-TTY stdin (scripted setup) skips it.
  if [[ ! -t 0 ]]; then
    log_info "Skipping SSH authentication test (non-interactive stdin)"
    return 0
  fi

  # First verify github.com host keys against the published fingerprints
  # (never blindly trust via accept-new); abort the check on mismatch.
  log_info "Testing SSH authentication with GitHub..."
  if ! ensure_github_known_hosts; then
    log_error "Refusing SSH authentication test: github.com host key could not be verified."
    return 1
  fi

  # Use -F /dev/null to bypass ~/.ssh/config entirely: a `Host github.com`
  # entry with another account's IdentityFile would otherwise make the check
  # pass with the wrong key (issue #69). IdentitiesOnly=yes further ensures
  # the agent cannot silently substitute another key.
  if ssh_output=$(ssh -F /dev/null -i "$expanded_key" -o IdentitiesOnly=yes -o IdentityAgent=none -o StrictHostKeyChecking=yes -o ConnectTimeout=10 -T git@github.com 2>&1); then
    # SSH returns 1 on success with GitHub (it's expected)
    ssh_auth_ok=true
  elif echo "$ssh_output" | grep -q "successfully authenticated"; then
    ssh_auth_ok=true
  fi

  if [[ "$ssh_auth_ok" == "true" ]]; then
    # Parse the GitHub login from the output (e.g. "Hi account-a! ...")
    local gh_login=""
    gh_login=$(echo "$ssh_output" | sed -n 's/.*Hi \([a-zA-Z0-9_-]*\)!.*/\1/p' | head -n1)
    if [[ -n "$gh_login" ]]; then
      log_success "SSH authentication successful as GitHub user: $gh_login"
      # Warn if that login is already used by another configured account
      if [[ -n "${STATE_JSON:-}" ]]; then
        local clash
        clash=$(echo "$STATE_JSON" | jq -r --arg login "$gh_login" \
          '.accounts[] | select(.git_email | ascii_downcase | contains($login | ascii_downcase) | not) | .id' 2>/dev/null || true)
        # Check by matching the login against the account id/alias/name too
        local existing
        existing=$(echo "$STATE_JSON" | jq -r --arg login "$gh_login" \
          '[.accounts[] | select((.id == $login) or (.ssh_alias == $login) or (.name | ascii_downcase == ($login | ascii_downcase)))] | .[0].id // empty' 2>/dev/null || true)
        if [[ -n "$existing" ]]; then
          log_warn "GitHub login '$gh_login' is already used by configured account '$existing'."
        fi
      fi
    else
      log_success "SSH authentication successful"
    fi
  else
    log_error "SSH authentication failed. Have you added the public key to GitHub?"
    echo "  Public key: ${expanded_key}.pub"
    echo "  Add it at: https://github.com/settings/ssh/new"
    return 1
  fi
}

# Check the generated account ID is not already taken, and that the ID, the SSH
# alias and the workspaces do not clash with those of another account
check_prompt_duplicate() {
  local account_id conflict
  account_id=$(generate_id "$PROMPT_NAME")

  if account_exists "$account_id"; then
    log_error "Account '$PROMPT_NAME' already exists!"
    return 1
  fi

  conflict=$(new_account_conflict "$account_id" "$PROMPT_SSH_ALIAS" "$(build_workspaces_json)")
  if [[ -n "$conflict" ]]; then
    log_error "$conflict"
    return 1
  fi
}

# Run all candidate checks; leaves the blocking-issue count in PROMPT_ISSUES
validate_account_candidate() {
  PROMPT_ISSUES=0

  echo
  log_info "Validating configuration..."
  check_prompt_workspaces
  check_prompt_ssh_key || ((PROMPT_ISSUES += 1))
  check_prompt_duplicate || ((PROMPT_ISSUES += 1))
}

# Render the collected workspaces as a JSON array on stdout
build_workspaces_json() {
  # Built with jq --args (issue #101) instead of string concatenation: a
  # workspace containing quotes/spaces is escaped by jq, so the result is
  # always valid JSON and can never inject extra array elements or kill
  # `gas add` under set -e with a raw jq parse error.
  require_jq
  jq -nc --args '$ARGS.positional' --args "${PROMPT_WORKSPACES[@]}"
}

# Publish the validated PROMPT_* values into the ACCOUNT_* globals
publish_account_info() {
  ACCOUNT_ID=$(generate_id "$PROMPT_NAME")
  ACCOUNT_NAME="$PROMPT_NAME"
  ACCOUNT_SSH_ALIAS="$PROMPT_SSH_ALIAS"
  ACCOUNT_SSH_KEY_PATH="$PROMPT_SSH_KEY_PATH"
  ACCOUNT_WORKSPACES_JSON=$(build_workspaces_json)
  ACCOUNT_GIT_NAME="$PROMPT_GIT_NAME"
  ACCOUNT_GIT_EMAIL="$PROMPT_GIT_EMAIL"

  # Build the single account object once (issue #109): every add_account
  # caller passes this one JSON object instead of seven positional
  # parameters, so a value can never be misrouted by argument order.
  ACCOUNT_JSON=$(jq -nc \
    --arg id "$ACCOUNT_ID" \
    --arg name "$ACCOUNT_NAME" \
    --arg ssh_alias "$ACCOUNT_SSH_ALIAS" \
    --arg ssh_key_path "$ACCOUNT_SSH_KEY_PATH" \
    --argjson workspaces "$ACCOUNT_WORKSPACES_JSON" \
    --arg git_name "$ACCOUNT_GIT_NAME" \
    --arg git_email "$ACCOUNT_GIT_EMAIL" \
    '{id: $id, name: $name, ssh_alias: $ssh_alias, ssh_key_path: $ssh_key_path, workspaces: $workspaces, git_name: $git_name, git_email: $git_email}')
}

# Interactive prompts to collect account info
# Sets global ACCOUNT_* variables directly instead of returning via stdout.
# Returns 1 when the user aborts and 2 when the input ends first; both leave
# the ACCOUNT_* globals unchanged.
prompt_account_info() {
  PROMPT_WORKSPACES=()
  prompt_account_fields || return

  # Validation and confirmation loop
  while true; do
    render_account_summary
    validate_account_candidate
    echo
    if [[ $PROMPT_ISSUES -eq 0 ]]; then
      publish_account_info
      return 0
    fi
    # There are issues - show menu to fix them
    fix_account_menu || return
  done
}
