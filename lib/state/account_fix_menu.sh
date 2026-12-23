#!/usr/bin/env bash
# Fix-menu editors for the interactive account prompt: the parameterized
# per-field edit helper, the workspaces submenu and fix_account_menu, which
# prompt_account_info (lib/state/account_prompt.sh) calls when candidate
# checks find issues. Edits the shared PROMPT_* globals in place.

# Fix menu: edit one scalar field through the shared read-validate-assign
# skeleton (F-DEAD-002, #114) — one definition instead of five copy-pasted
# editors. Arguments: prompt label, current value, target PROMPT_* global
# name, validator function, warning message. The current value arrives as
# an argument (never read back through indirect expansion) so the helper
# stays safe under `set -u`; the write goes through printf -v '%s', the
# bash-3.2-safe indirect assignment (no declare -n namerefs; %s, not %b,
# for empty values — see _decode_account_field in lib/state/state.sh).
# A new value is typed, so it also ends the field's <target>_DEFAULTED flag.
fix_menu_edit_field() {
  local label="$1"
  local cur_val="$2"
  local target_var="$3"
  local validator="$4"
  local warn_msg="$5"
  local new_val

  prompt_line new_val "$label [$cur_val]: " || return
  if [[ -n "$new_val" ]]; then
    if "$validator" "$new_val"; then
      printf -v "$target_var" '%s' "$new_val"
      printf -v "${target_var}_DEFAULTED" '%s' false
    else
      log_warn "$warn_msg"
    fi
  fi
}

# Give each field that still holds an accepted default the default of the new
# account name. The key path follows only a workspace that moves.
refresh_prompt_defaults() {
  if [[ "$PROMPT_SSH_ALIAS_DEFAULTED" == "true" ]]; then
    PROMPT_SSH_ALIAS=$(default_prompt_ssh_alias)
  fi
  if [[ "$PROMPT_WORKSPACES_DEFAULTED" == "true" ]]; then
    PROMPT_WORKSPACES[0]=$(default_prompt_workspace)
    if [[ "$PROMPT_SSH_KEY_PATH_DEFAULTED" == "true" ]]; then
      PROMPT_SSH_KEY_PATH=$(default_prompt_ssh_key)
    fi
  fi
}

# Fix menu (workspaces): add a workspace
fix_menu_workspace_add() {
  local new_ws
  prompt_line new_ws "New workspace folder: " || return
  if [[ -n "$new_ws" ]] && prompt_workspace_ok "$new_ws"; then
    PROMPT_WORKSPACES+=("$new_ws")
    log_success "Added workspace: $new_ws"
  fi
}

# Fix menu (workspaces): remove a workspace by index
fix_menu_workspace_remove() {
  local rm_idx

  if [[ ${#PROMPT_WORKSPACES[@]} -le 1 ]]; then
    log_warn "Cannot remove the last workspace. At least one is required."
    return 0
  fi

  prompt_line rm_idx "Index to remove (0-$((${#PROMPT_WORKSPACES[@]}-1))): " || return
  if [[ "$rm_idx" =~ ^[0-9]+$ ]] && [[ $rm_idx -lt ${#PROMPT_WORKSPACES[@]} ]]; then
    log_info "Removed workspace: ${PROMPT_WORKSPACES[$rm_idx]}"
    unset 'PROMPT_WORKSPACES[rm_idx]'
    # Re-index array
    PROMPT_WORKSPACES=("${PROMPT_WORKSPACES[@]}")
    # An accepted default is always the first workspace: new ones go last
    if [[ $rm_idx -eq 0 ]]; then
      PROMPT_WORKSPACES_DEFAULTED=false
    fi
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
    prompt_line ws_action "Workspace action: " || return
    case "$ws_action" in
      a|A)
        fix_menu_workspace_add || return
        ;;
      r|R)
        fix_menu_workspace_remove || return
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
# Returns 1 when the user aborts, 2 when the input ends, 0 otherwise
# (validation re-runs).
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
  prompt_line choice "Your choice: " || return

  case "$choice" in
    1)
      fix_menu_edit_field "Account name" "$PROMPT_NAME" PROMPT_NAME validate_account_name \
        "Invalid name. Use alphanumeric characters, dashes, or underscores." || return
      refresh_prompt_defaults
      ;;
    2)
      fix_menu_workspaces || return
      ;;
    3)
      fix_menu_edit_field "SSH alias" "$PROMPT_SSH_ALIAS" PROMPT_SSH_ALIAS validate_ssh_alias \
        "Invalid SSH alias. Use alphanumeric characters, dashes, or underscores." || return
      ;;
    4)
      fix_menu_edit_field "SSH key path" "$PROMPT_SSH_KEY_PATH" PROMPT_SSH_KEY_PATH validate_key_path \
        "Invalid key path (no control characters or shell metacharacters; spaces allowed)." || return
      ;;
    5)
      fix_menu_edit_field "Git user.name" "$PROMPT_GIT_NAME" PROMPT_GIT_NAME validate_gitconfig_value \
        "Invalid name (no control characters, quotes, backslashes or comment starters)." || return
      ;;
    6)
      fix_menu_edit_field "Git user.email" "$PROMPT_GIT_EMAIL" PROMPT_GIT_EMAIL validate_email \
        "Invalid email format." || return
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
