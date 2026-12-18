#!/usr/bin/env bash
# Fix-menu editors for the interactive account prompt: the per-field edit
# helpers, the workspaces submenu and fix_account_menu, which prompt_account_info
# (lib/state/account_prompt.sh) calls when candidate checks find issues.
# Edits the shared PROMPT_* globals in place.

# Fix menu: edit the account name
fix_menu_edit_name() {
  local new_val
  read -rp "Account name [$PROMPT_NAME]: " new_val
  if [[ -n "$new_val" ]]; then
    if validate_account_name "$new_val"; then
      PROMPT_NAME="$new_val"
    else
      log_warn "Invalid name. Use alphanumeric characters, dashes, or underscores."
    fi
  fi
}

# Fix menu: edit the SSH alias
fix_menu_edit_alias() {
  local new_val
  read -rp "SSH alias [$PROMPT_SSH_ALIAS]: " new_val
  if [[ -n "$new_val" ]]; then
    if validate_ssh_alias "$new_val"; then
      PROMPT_SSH_ALIAS="$new_val"
    else
      log_warn "Invalid SSH alias. Use alphanumeric characters, dashes, or underscores."
    fi
  fi
}

# Fix menu: edit the SSH key path
fix_menu_edit_key() {
  local new_val
  read -rp "SSH key path [$PROMPT_SSH_KEY_PATH]: " new_val
  if [[ -n "$new_val" ]]; then
    if validate_key_path "$new_val"; then
      PROMPT_SSH_KEY_PATH="$new_val"
    else
      log_warn "Invalid key path (no control characters or shell metacharacters; spaces allowed)."
    fi
  fi
}

# Fix menu: edit the Git user.name
fix_menu_edit_git_name() {
  local new_val
  read -rp "Git user.name [$PROMPT_GIT_NAME]: " new_val
  if [[ -n "$new_val" ]]; then
    if validate_gitconfig_value "$new_val"; then
      PROMPT_GIT_NAME="$new_val"
    else
      log_warn "Invalid name (no control characters, quotes, backslashes or comment starters)."
    fi
  fi
}

# Fix menu: edit the Git user.email
fix_menu_edit_git_email() {
  local new_val
  read -rp "Git user.email [$PROMPT_GIT_EMAIL]: " new_val
  if [[ -n "$new_val" ]]; then
    if validate_email "$new_val"; then
      PROMPT_GIT_EMAIL="$new_val"
    else
      log_warn "Invalid email format."
    fi
  fi
}

# Fix menu (workspaces): add a workspace
fix_menu_workspace_add() {
  local new_ws
  read -rp "New workspace folder: " new_ws
  if [[ -n "$new_ws" ]]; then
    if validate_workspace_path "$new_ws"; then
      PROMPT_WORKSPACES+=("$new_ws")
      log_success "Added workspace: $new_ws"
    else
      log_warn "Invalid workspace path (no quotes, backslashes or control characters)."
    fi
  fi
}

# Fix menu (workspaces): remove a workspace by index
fix_menu_workspace_remove() {
  local rm_idx

  if [[ ${#PROMPT_WORKSPACES[@]} -le 1 ]]; then
    log_warn "Cannot remove the last workspace. At least one is required."
    return 0
  fi

  read -rp "Index to remove (0-$((${#PROMPT_WORKSPACES[@]}-1))): " rm_idx
  if [[ "$rm_idx" =~ ^[0-9]+$ ]] && [[ $rm_idx -lt ${#PROMPT_WORKSPACES[@]} ]]; then
    log_info "Removed workspace: ${PROMPT_WORKSPACES[$rm_idx]}"
    unset 'PROMPT_WORKSPACES[rm_idx]'
    # Re-index array
    PROMPT_WORKSPACES=("${PROMPT_WORKSPACES[@]}")
  else
    log_warn "Invalid index."
  fi
}

# Fix menu (workspaces): add/remove submenu loop
fix_menu_workspaces() {
  local ws_idx ws ws_action

  while true; do
    echo
    echo "Current workspaces:"
    ws_idx=0
    for ws in "${PROMPT_WORKSPACES[@]}"; do
      echo "  [$ws_idx] $ws"
      ws_idx=$((ws_idx + 1))
    done
    echo
    echo "  [a] Add new workspace"
    echo "  [r] Remove workspace by index"
    echo "  [d] Done"
    echo
    read -rp "Workspace action: " ws_action
    case "$ws_action" in
      a|A)
        fix_menu_workspace_add
        ;;
      r|R)
        fix_menu_workspace_remove
        ;;
      d|D)
        break
        ;;
      *)
        log_warn "Invalid choice."
        ;;
    esac
  done
}

# Show the fix menu and apply the chosen edit.
# Returns 1 when the user aborts, 0 otherwise (validation re-runs).
fix_account_menu() {
  local choice

  log_warn "Please fix the issues above before continuing."
  echo
  echo "Options:"
  echo "  [1]   Edit account name"
  echo "  [2]   Manage workspaces (add/remove)"
  echo "  [3]   Edit SSH alias"
  echo "  [4]   Edit SSH key path"
  echo "  [5]   Edit Git user.name"
  echo "  [6]   Edit Git user.email"
  echo "  [t]   Test SSH authentication again"
  echo "  [a]   Abort this account"
  echo
  read -rp "Your choice: " choice

  case "$choice" in
    1)
      fix_menu_edit_name
      ;;
    2)
      fix_menu_workspaces
      ;;
    3)
      fix_menu_edit_alias
      ;;
    4)
      fix_menu_edit_key
      ;;
    5)
      fix_menu_edit_git_name
      ;;
    6)
      fix_menu_edit_git_email
      ;;
    t|T)
      # Re-run validation by continuing the loop
      log_info "Re-testing SSH authentication..."
      ;;
    a|A)
      log_info "Account setup aborted."
      return 1
      ;;
    *)
      log_warn "Invalid choice. Please enter 1-6, t, or a."
      ;;
  esac
  return 0
}
