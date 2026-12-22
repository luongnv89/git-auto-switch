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

# Issue #70/#106: the shared precheck behind every Git managed-block rewrite.
# Warns about workspaces in the existing includeIf block that are not in
# config.json, asks before removing them in interactive mode, and records
# them in GAS_REMOVED_GIT_WORKSPACES for the apply summary. Returns 0 when
# the rewrite may proceed, 1 when the user chose to keep the existing block.
# Reads GAS_NO_PROMPT (issue #110) instead of a "true"/"false" string param.
gas_git_managed_block_precheck() {
  local no_prompt="${GAS_NO_PROMPT:-false}"

  # Issue #70: the removed-workspace collector must exist even on the
  # 'gas apply <id|alias>' path, where cmd_apply returns before its own init.
  # The :- form is the repo's set -u guard and is safe on Bash 3.2, where
  # += on an unset variable is an unbound-variable error.
  GAS_REMOVED_GIT_WORKSPACES="${GAS_REMOVED_GIT_WORKSPACES:-}"

  if [[ ! -f "$GIT_CONFIG" ]]; then
    return 0
  fi

  if ! grep -q "$MARKER_START" "$GIT_CONFIG"; then
    return 0
  fi

  # Issue #70: detect workspaces in the existing block not in current state
  local existing_ws current_ws unknown_ws="" requested_ws=""
  existing_ws=$(extract_managed_git_workspaces "$GIT_CONFIG")
  if [[ -n "$existing_ws" && -n "${STATE_JSON:-}" ]]; then
    current_ws=$(echo "$STATE_JSON" | jq -r '.accounts[].workspaces[]' 2>/dev/null | while IFS= read -r w; do expand_path "$w"; done || true)
    while IFS= read -r ws_path; do
      [[ -z "$ws_path" ]] && continue
      # Strip trailing slash for comparison
      ws_path="${ws_path%/}"
      if echo "$current_ws" | grep -qxF "$ws_path"; then
        continue
      fi
      # 'gas update --remove-workspace' is the answer already (issue #224).
      if echo "${GAS_REQUESTED_WORKSPACE_REMOVALS:-}" | grep -qxF "$ws_path"; then
        requested_ws+="$ws_path"$'\n'
      else
        unknown_ws+="$ws_path"$'\n'
      fi
    done <<< "$existing_ws"
  fi

  if [[ -n "$unknown_ws" ]]; then
    log_warn "The existing managed Git includeIf block contains workspaces not in config.json:"
    echo "$unknown_ws" | while IFS= read -r w; do
      if [[ -n "$w" ]]; then echo "  - $w"; fi
    done
    if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
      log_info "[dry-run] Would remove these workspaces from the managed block (asks first on a terminal without --yes)"
      return 0
    fi
    if [[ "$no_prompt" != "true" && -t 0 ]]; then
      local confirm=""
      read -rp "Remove these workspaces from the managed Git includeIf block? [y/N] " confirm
      if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
        return 1
      fi
    else
      log_warn "Non-interactive mode: removing unknown workspaces without confirmation."
    fi
    # Issue #70 criterion 4: record what was removed so the final apply
    # summary can list every removed workspace.
    GAS_REMOVED_GIT_WORKSPACES+="$unknown_ws"
  fi
  GAS_REMOVED_GIT_WORKSPACES+="$requested_ws"
  return 0
}

# Remove managed includeIf blocks from ~/.gitconfig.
# Non-interactive behavior comes from GAS_NO_PROMPT (issue #110), read by the
# precheck directly.
remove_managed_git_includes() {
  if ! gas_git_managed_block_precheck; then
    log_info "Keeping existing managed Git includeIf block (workspaces preserved)."
    return 0
  fi

  if [[ ! -f "$GIT_CONFIG" ]]; then
    return 0
  fi

  if grep -q "$MARKER_START" "$GIT_CONFIG"; then
    # Pre-remove backup via create_backup (issue #105): owner-only 0600 under
    # BACKUP_DIR and rotated by prune_backups, not a raw world-readable .bak.
    create_backup "$GIT_CONFIG" "gitconfig"

    # Issue #106 (F-BUG-010): one atomic compose -> same-dir temp -> chmod 600
    # -> rename over the resolved target; a failure leaves the previous block
    # intact and writes through symlinks instead of replacing them.
    if ! atomic_write_managed_block "$GIT_CONFIG" ""; then
      log_error "Could not rewrite $GIT_CONFIG; the previous content is intact."
      return 1
    fi

    log_info "Removed existing managed Git includeIf blocks"
  fi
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

# _preview_git_config — apply_git_config under GAS_DRY_RUN: the same generators
# and precheck, no write (issue #227).
_preview_git_config() {
  local account_count config_path content include_block
  account_count=$(get_account_count)
  for ((i=0; i<account_count; i++)); do
    read_account_fields "$i"
    config_path="$HOME/.gitconfig-$ACCT_ID"
    content=$(_generate_git_config_file_from_fields) || return 1
    if file_has_content "$config_path" "$content"; then
      log_info "[dry-run] No change to $config_path"
    else
      log_info "[dry-run] Would write $config_path:"
      preview_block "$content"
    fi
  done

  include_block=$(generate_git_include_block) || return 1
  gas_git_managed_block_precheck
  preview_managed_block "$GIT_CONFIG" "$include_block"
}

# Apply Git configuration for all accounts
# Non-interactive behavior comes from GAS_NO_PROMPT (issue #110), read by the
# precheck directly.
apply_git_config() {
  require_jq

  if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
    _preview_git_config
    return $?
  fi

  # Backup existing configs
  backup_git_config

  # Create per-account config files
  local account_count
  account_count=$(get_account_count)

  for ((i=0; i<account_count; i++)); do
    read_account_fields "$i"
    _create_git_config_file_from_fields
  done

  # Issue #106: generate the replacement BEFORE any mutation of GIT_CONFIG,
  # so a generator failure leaves the existing file untouched. The || guard
  # matters outside the entry script's set -e (bats): a failed substitution
  # must not continue with an empty block, which would remove the old block
  # and install nothing.
  local include_block
  include_block=$(generate_git_include_block) || return 1

  # Ensure .gitconfig exists
  touch "$GIT_CONFIG"

  # Issue #70: warns about unknown workspaces; a decline keeps the old block.
  if ! gas_git_managed_block_precheck; then
    # Issue #166: record the keep so the apply summary reports this block as
    # kept, not updated; the skip itself stays a success (exit 0).
    GAS_GIT_BLOCK_KEPT=true
    log_info "Keeping existing managed Git includeIf block (workspaces preserved)."
    return 0
  fi

  if grep -q "$MARKER_START" "$GIT_CONFIG"; then
    create_backup "$GIT_CONFIG" "gitconfig"
  fi

  # Issue #106: one atomic rewrite — old block out, new block in, a single
  # rename — instead of an in-place sed removal followed by a separate append.
  if ! atomic_write_managed_block "$GIT_CONFIG" "$include_block"; then
    log_error "Could not rewrite $GIT_CONFIG; the previous content is intact."
    return 1
  fi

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
