#!/usr/bin/env bash
# Change an existing account

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

# Every change is made in memory and saved at once, so a rejected value leaves
# config.json as it was (issue #224).
cmd_update() {
  parse_flags update "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  # Check if initialized
  if ! load_state; then
    die "Not initialized" "run 'gas init' first"
  fi

  local id old_id
  id=$(_update_resolve_account_id "$GAS_UPDATE_TARGET")
  if [[ -z "$id" ]]; then
    die "Account '$GAS_UPDATE_TARGET' not found (looked up by id and ssh_alias)" "run 'gas list' to see the available accounts"
  fi
  old_id="$id"

  # The state helpers report each change as done; that is too early here.
  if [[ -n "$GAS_UPDATE_GIT_NAME" ]]; then
    update_account "$id" git_name "$GAS_UPDATE_GIT_NAME" >/dev/null
  fi
  if [[ -n "$GAS_UPDATE_GIT_EMAIL" ]]; then
    update_account "$id" git_email "$GAS_UPDATE_GIT_EMAIL" >/dev/null
  fi
  _update_workspaces "$id"
  if [[ -n "$GAS_UPDATE_NAME" ]]; then
    rename_account "$id" "$GAS_UPDATE_NAME" >/dev/null
    id=$(generate_id "$GAS_UPDATE_NAME")
  fi

  if ! validate_state; then
    die "Account '$old_id' was not updated" "fix the errors above, then run the command again"
  fi
  save_state

  # Apply configuration automatically
  echo
  log_info "Applying configuration..."
  cmd_apply

  if [[ "$id" != "$old_id" ]]; then
    _remove_old_git_config "$old_id" "$id"
    log_info "Account '$old_id' now has the id '$id'"
  fi
  log_success "Account '$id' updated successfully!"
}

# _update_resolve_account_id <id|alias> — prints the id of the account; an id
# wins over the same text used as another account's SSH alias.
_update_resolve_account_id() {
  if account_exists "$1"; then
    printf '%s\n' "$1"
    return 0
  fi
  get_account_by_id_or_alias "$1" | jq -rs '.[0].id // empty'
}

# _update_workspaces <id> — takes the --remove-workspace folders out of the
# account and appends the --add-workspace ones. The removed ones are listed in
# GAS_REQUESTED_WORKSPACE_REMOVALS, so that apply does not ask about them again.
_update_workspaces() {
  local id="$1" i j workspace target found
  local kept=() remaining=()
  GAS_REQUESTED_WORKSPACE_REMOVALS=""
  if [[ ${#GAS_UPDATE_REMOVE_WORKSPACES[@]} -eq 0 && ${#GAS_UPDATE_ADD_WORKSPACES[@]} -eq 0 ]]; then
    return 0
  fi

  parse_account_fields "$(get_account "$id")"
  for ((j=0; j<${#ACCT_WORKSPACES[@]}; j++)); do
    kept+=("${ACCT_WORKSPACES[j]}")
  done

  for ((i=0; i<${#GAS_UPDATE_REMOVE_WORKSPACES[@]}; i++)); do
    target=$(expand_path "${GAS_UPDATE_REMOVE_WORKSPACES[i]}")
    found=false
    remaining=()
    for ((j=0; j<${#kept[@]}; j++)); do
      if [[ "$(expand_path "${kept[j]}")" == "$target" ]]; then
        found=true
      else
        remaining+=("${kept[j]}")
      fi
    done
    if [[ "$found" != true ]]; then
      die "Account '$id' has no workspace '${GAS_UPDATE_REMOVE_WORKSPACES[i]}'" "run 'gas list' to see its workspaces"
    fi
    GAS_REQUESTED_WORKSPACE_REMOVALS+="$target"$'\n'
    # Bash 3.2 set -u rejects "${remaining[@]}" on an empty array.
    kept=()
    if [[ ${#remaining[@]} -gt 0 ]]; then kept=("${remaining[@]}"); fi
  done

  for ((i=0; i<${#GAS_UPDATE_ADD_WORKSPACES[@]}; i++)); do
    workspace="${GAS_UPDATE_ADD_WORKSPACES[i]}"
    # Git compares includeIf "gitdir:" as text with the absolute path of the
    # repository, so a path in another spelling is saved but never matches.
    # shellcheck disable=SC2088  # ~ is stored as typed; expand_path expands it
    case "$workspace" in
      *//*|*/./*|*/.|*/../*|*/..)
        die "Workspace '$workspace' contains '//', '/.' or '/..'" "give the plain path of the folder"
        ;;
      /*|"~"|"~/"*) ;;
      *) die "Workspace '$workspace' is not an absolute path" "start it with / or ~/" ;;
    esac
    if [[ ! -d "$(expand_path "$workspace")" ]]; then
      log_warn "Workspace does not exist yet: $workspace"
    fi
    kept+=("$workspace")
  done

  if [[ ${#kept[@]} -eq 0 ]]; then
    die "Account '$id' needs at least one workspace" "add another one with --add-workspace, or run 'gas remove $id' to drop the account"
  fi
  update_account "$id" workspaces "$(jq -nc '$ARGS.positional' --args -- "${kept[@]}")" >/dev/null
}

# _remove_old_git_config <old_id> <id> — deletes the file that a renamed account
# left behind, unless ~/.gitconfig still includes it: a kept managed block or a
# dry run leaves the old include in place, and without the file the workspace
# would lose its identity.
_remove_old_git_config() {
  local old_id="$1"
  local config_file="$HOME/.gitconfig-$old_id"
  # One file under both names: ids that differ only in case, on macOS.
  if [[ ! -f "$config_file" || "$config_file" -ef "$HOME/.gitconfig-$2" ]]; then
    return 0
  fi
  if grep -qE "/\.gitconfig-$old_id\"?[[:space:]]*\$" "$GIT_CONFIG" 2>/dev/null; then
    log_warn "Kept $config_file: $GIT_CONFIG still includes it"
    log_hint "run 'gas apply' to include the file of the new id, then delete the old one"
    return 0
  fi
  rm "$config_file"
  log_info "Removed $config_file"
}
