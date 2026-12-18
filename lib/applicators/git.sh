#!/usr/bin/env bash
# Apply Git configuration

# Backup Git config
backup_git_config() {
  create_backup "$GIT_CONFIG" "gitconfig"

  # Also backup per-account configs
  for f in "$HOME"/.gitconfig-*; do
    if [[ -f "$f" ]]; then
      create_backup "$f" "$(basename "$f")"
    fi
  done
}

# Extract workspace paths from the existing managed includeIf blocks.
# Emits one gitdir path per line (the raw path after "gitdir:"). Used by
# issue #70 to detect workspaces about to be removed.
extract_managed_git_workspaces() {
  local config_file="${1:-$GIT_CONFIG}"
  [[ -f "$config_file" ]] || return 0
  sed -n "/$MARKER_START/,/$MARKER_END/p" "$config_file" 2>/dev/null \
    | sed -n 's/.*gitdir:\([^"]*\).*/\1/p'
}

# Remove managed includeIf blocks from ~/.gitconfig.
# Issue #70: lists workspaces in the existing block that are not in config.json
# and asks for confirmation in interactive mode.
# $1 (optional): "true" = non-interactive (no_prompt).
remove_managed_git_includes() {
  local no_prompt="${1:-false}"

  # Issue #70: the removed-workspace collector must exist even on the
  # 'gas apply <id|alias>' path, where cmd_apply returns before its own init.
  # The :- form is the repo's set -u guard and is safe on Bash 3.2, where
  # += on an unset variable is an unbound-variable error.
  GAS_REMOVED_GIT_WORKSPACES="${GAS_REMOVED_GIT_WORKSPACES:-}"

  if [[ ! -f "$GIT_CONFIG" ]]; then
    return 0
  fi

  if grep -q "$MARKER_START" "$GIT_CONFIG"; then
    # Issue #70: detect workspaces in the existing block not in current state
    local existing_ws current_ws unknown_ws=""
    existing_ws=$(extract_managed_git_workspaces "$GIT_CONFIG")
    if [[ -n "$existing_ws" && -n "${STATE_JSON:-}" ]]; then
      current_ws=$(echo "$STATE_JSON" | jq -r '.accounts[].workspaces[]' 2>/dev/null | while IFS= read -r w; do expand_path "$w"; done || true)
      while IFS= read -r ws_path; do
        [[ -z "$ws_path" ]] && continue
        # Strip trailing slash for comparison
        ws_path="${ws_path%/}"
        if ! echo "$current_ws" | grep -qxF "$ws_path"; then
          unknown_ws+="$ws_path"$'\n'
        fi
      done <<< "$existing_ws"
    fi

    if [[ -n "$unknown_ws" ]]; then
      log_warn "The existing managed Git includeIf block contains workspaces not in config.json:"
      echo "$unknown_ws" | while IFS= read -r w; do
        if [[ -n "$w" ]]; then echo "  - $w"; fi
      done
      if [[ "$no_prompt" != "true" && -t 0 ]]; then
        local confirm=""
        read -rp "Remove these workspaces from the managed Git includeIf block? [y/N] " confirm
        if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
          log_info "Keeping existing managed Git includeIf block (workspaces preserved)."
          return 0
        fi
      else
        log_warn "Non-interactive mode: removing unknown workspaces without confirmation."
      fi
      # Issue #70 criterion 4: record what was removed so the final apply
      # summary can list every removed workspace.
      GAS_REMOVED_GIT_WORKSPACES+="$unknown_ws"
    fi

    # Pre-remove backup via create_backup (issue #105): owner-only 0600 under
    # BACKUP_DIR and rotated by prune_backups, not a raw world-readable .bak.
    create_backup "$GIT_CONFIG" "gitconfig"

    # Remove the managed block
    if [[ "$(uname)" == "Darwin" ]]; then
      sed -i '' "/$MARKER_START/,/$MARKER_END/d" "$GIT_CONFIG"
    else
      sed -i "/$MARKER_START/,/$MARKER_END/d" "$GIT_CONFIG"
    fi

    log_info "Removed existing managed Git includeIf blocks"
  fi
}

# Create per-account gitconfig file
create_git_config_file() {
  parse_account_fields "$1"
  _create_git_config_file_from_fields
}

# Create from ACCT_* globals so the apply loop does not re-parse account JSON.
_create_git_config_file_from_fields() {
  local id="$ACCT_ID"
  local config_path="$HOME/.gitconfig-$id"
  local content
  content=$(_generate_git_config_file_from_fields)

  echo "$content" > "$config_path"
  log_info "Created Git config: $config_path"
}

# Apply Git configuration for all accounts
# $1 (optional): "true" = non-interactive (no_prompt), passed to remove_managed_git_includes
apply_git_config() {
  require_jq
  local no_prompt="${1:-false}"

  # Backup existing configs
  backup_git_config

  # Remove old managed includeIf blocks (issue #70: warns about unknown workspaces)
  remove_managed_git_includes "$no_prompt"

  # Create per-account config files
  local account_count
  account_count=$(get_account_count)

  for ((i=0; i<account_count; i++)); do
    read_account_fields "$i"
    _create_git_config_file_from_fields
  done

  # Generate and append includeIf blocks
  local include_block
  include_block=$(generate_git_include_block)

  # Ensure .gitconfig exists
  touch "$GIT_CONFIG"

  echo "$include_block" >> "$GIT_CONFIG"

  log_success "Git config updated with includeIf blocks"
}

# Set default Git identity
set_default_git_identity() {
  parse_account_fields "$1"
  local git_name="$ACCT_GIT_NAME" git_email="$ACCT_GIT_EMAIL"

  git config --global user.name "$git_name"
  git config --global user.email "$git_email"

  log_success "Set default Git identity: $git_name <$git_email>"
}
