#!/usr/bin/env bash
# Apply Git hooks

# _preview_hook <type> <content> — the dry-run line for one hook file.
_preview_hook() {
  local hook_path="$HOOKS_DIR/$1"
  if [[ -x "$hook_path" ]] && file_has_content "$hook_path" "$2"; then
    log_info "[dry-run] No change to the $1 hook: $hook_path"
  elif [[ -f "$hook_path" ]]; then
    log_info "[dry-run] Would replace the $1 hook: $hook_path"
  else
    log_info "[dry-run] Would install the $1 hook: $hook_path"
  fi
}

# Install pre-commit hook globally
apply_pre_commit_hook() {
  if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
    _preview_hook pre-commit "$(generate_pre_commit_hook)"
    _preview_hook pre-push "$(generate_chained_hook pre-push)"
    _preview_hook commit-msg "$(generate_chained_hook commit-msg)"
    return 0
  fi

  # Create hooks directory
  mkdir -p "$HOOKS_DIR"

  # Generate and write the gas pre-commit hook
  local hook_content
  hook_content=$(generate_pre_commit_hook)

  local hook_path="$HOOKS_DIR/pre-commit"

  # Backup existing hook if present
  if [[ -f "$hook_path" ]]; then
    create_backup "$hook_path" "pre-commit"
  fi

  echo "$hook_content" > "$hook_path"
  chmod +x "$hook_path"

  log_success "Installed pre-commit hook: $hook_path"

  # Issue #73: also install chained wrappers for pre-push and commit-msg
  # so that repos with their own hooks in .git/hooks still run them even
  # when core.hooksPath points at $HOOKS_DIR.
  local chained_types="pre-push commit-msg"
  local ht chained_content chained_path
  for ht in $chained_types; do
    chained_content=$(generate_chained_hook "$ht")
    chained_path="$HOOKS_DIR/$ht"
    if [[ -f "$chained_path" ]]; then
      create_backup "$chained_path" "$ht"
    fi
    echo "$chained_content" > "$chained_path"
    chmod +x "$chained_path"
    log_info "Installed chained $ht hook: $chained_path"
  done
}

# Configure git to use global hooks directory.
# Issue #73 criterion 4: an existing global core.hooksPath is NEVER replaced
# without the user agreeing. Interactive runs prompt [y/N] and keep the
# existing value on anything but "y"; non-interactive runs (also --yes /
# --no-prompt, read from the GAS_NO_PROMPT global — issue #110) warn and
# leave it untouched. The value is only written when it is absent or already
# equal.
configure_global_hooks() {
  local no_prompt="${GAS_NO_PROMPT:-false}"
  local existing
  existing=$(git config --global core.hooksPath 2>/dev/null || echo "")

  if [[ -n "$existing" && "$existing" != "$HOOKS_DIR" ]]; then
    if [[ "$no_prompt" != "true" && -t 0 ]]; then
      if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
        log_info "[dry-run] Would ask before replacing the global core.hooksPath '$existing' with $HOOKS_DIR"
        return 0
      fi
      local confirm=""
      read -rp "Existing global core.hooksPath is '$existing'. Replace it with $HOOKS_DIR? [y/N] " confirm
      if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
        log_warn "Keeping existing global core.hooksPath: $existing"
        log_warn "Managed workspaces still get the gas hook via their includeIf gitconfig."
        return 0
      fi
    else
      log_warn "Existing global core.hooksPath is set to: $existing"
      log_warn "Not replacing it without confirmation (non-interactive). Repos outside"
      log_warn "managed workspaces keep using $existing."
      log_warn "Managed workspaces still get the gas hook via their includeIf gitconfig."
      return 0
    fi
  fi

  if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
    if [[ "$existing" == "$HOOKS_DIR" ]]; then
      log_info "[dry-run] No change to the global core.hooksPath: $existing"
    else
      log_info "[dry-run] Would set the global core.hooksPath: $HOOKS_DIR"
    fi
    return 0
  fi

  git config --global core.hooksPath "$HOOKS_DIR"
  log_info "Configured global hooks path: $HOOKS_DIR"
}

# Validate hook installation. Logs one message per problem, because gas validate
# turns each into a check.
validate_hook() {
  local errors=0

  # Check hook file exists
  if [[ ! -f "$HOOKS_DIR/pre-commit" ]]; then
    log_error "Pre-commit hook not found: $HOOKS_DIR/pre-commit"
    ((errors++))
  elif [[ ! -x "$HOOKS_DIR/pre-commit" ]]; then
    log_error "Pre-commit hook is not executable: $HOOKS_DIR/pre-commit"
    ((errors++))
  fi

  # Check global hooks path is configured. Only a MISSING global core.hooksPath
  # is an error: a value other than $HOOKS_DIR is a legitimate, user-preserved
  # configuration (issue #73 criterion 4) — managed workspaces still get the
  # gas hook via their includeIf gitconfig.
  local hooks_path
  hooks_path=$(git config --global core.hooksPath 2>/dev/null || echo "")
  if [[ -z "$hooks_path" ]]; then
    log_error "Global hooks path not configured, expected: $HOOKS_DIR"
    ((errors++))
  elif [[ "$hooks_path" != "$HOOKS_DIR" ]]; then
    log_warn "Global core.hooksPath is '$hooks_path' (preserved), not $HOOKS_DIR; only managed workspaces get the gas hook, via their includeIf gitconfig"
  fi

  return $errors
}
