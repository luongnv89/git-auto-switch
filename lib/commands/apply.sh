#!/usr/bin/env bash
# Apply configuration from state to system

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

cmd_apply() {
  parse_flags apply "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  # Check if initialized
  if ! load_state; then
    die "Not initialized" "run 'gas init' first"
  fi

  # Validate state before applying
  if ! validate_state; then
    die "Invalid state" "fix the errors above in $CONFIG_FILE, then run 'gas apply' again"
  fi

  # Issue #160: every apply run removes the legacy world-readable .bak copies
  # pre-#159 versions left beside the configs (a raw cp outside BACKUP_DIR,
  # so prune_backups never rotated them). Placed before the per-repo early
  # return below so `gas apply <id>` remediates upgraded machines too.
  cleanup_legacy_config_backups

  # Issue #70 criterion 4: aliases/workspaces removed from the managed blocks
  # during this run are collected here and listed in the final summary. This
  # init must happen BEFORE the per-repo early return below, because
  # apply_to_current_repo -> apply_ssh_config/apply_git_config -> the
  # remove_managed_* functions append to these collectors (they also guard
  # themselves with :- for Bash 3.2 set -u safety).
  GAS_REMOVED_SSH_ALIASES=""
  GAS_REMOVED_GITHUB_ALIASES=""
  GAS_REMOVED_GIT_WORKSPACES=""
  # Issue #166: per-run kept-block flags, set by the applicators on an
  # interactive decline of the managed-block confirm; reset here so one run
  # never leaks its decline into the next run's summary.
  GAS_SSH_BLOCK_KEPT=false
  GAS_GIT_BLOCK_KEPT=false

  # If an account ID is given, apply that account to the current repo only.
  if [[ -n "${GAS_APPLY_TARGET:-}" ]]; then
    apply_to_current_repo "$GAS_APPLY_TARGET"
    return $?
  fi

  local account_count
  account_count=$(get_account_count)

  if [[ $account_count -eq 0 ]]; then
    log_warn "No accounts configured. Nothing to apply."
    log_hint "run 'gas add' to add an account"
    return 0
  fi

  _apply_all_accounts "$account_count"
}

# _apply_all_accounts <account_count> — the system-wide steps of cmd_apply.
# Under GAS_DRY_RUN every step prints what it would write and writes nothing
# (issue #227). A new step needs the same guard; the HOME snapshot test in
# test/apply.bats fails without it.
_apply_all_accounts() {
  local account_count="$1"
  local dry_run="${GAS_DRY_RUN:-false}"

  echo
  if [[ "$dry_run" == "true" ]]; then
    log_info "[dry-run] Previewing configuration for $account_count account(s): no changes will be made"
  else
    log_info "Applying configuration for $account_count account(s)..."
  fi
  echo

  # Step 1: Ensure SSH keys exist
  run_steps 5 1 "Checking SSH keys..." _apply_ensure_ssh_keys "$account_count"

  # Step 1b: Verify github.com host keys before trusting them.
  log_info "Verifying github.com SSH host keys..."
  _apply_github_host_keys

  # Step 2: Apply SSH config
  run_steps 5 2 "Updating SSH config..." apply_ssh_config

  # Step 3: Apply Git config
  run_steps 5 3 "Updating Git config..." apply_git_config

  # Step 4: Install pre-commit hook
  run_steps 5 4 "Installing pre-commit hook..." _apply_install_hooks

  # Step 5: Rewrite remotes
  run_steps 5 5 "Rewriting repository remotes..." rewrite_all_remotes

  if [[ "$dry_run" == "true" ]]; then
    log_info "[dry-run] Would back up the existing files to $BACKUP_DIR and save the time of this run to $CONFIG_FILE"
    echo
    log_success "Dry-run complete — no changes made"
    echo
    return 0
  fi

  # Update last_applied in state
  save_state

  print_summary apply "$account_count"
}

# _apply_ensure_ssh_keys <account_count> — cmd_apply's Step 1 body (issue
# #112), moved verbatim so run_steps can drive it.
_apply_ensure_ssh_keys() {
  local account_count="$1"
  for ((i=0; i<account_count; i++)); do
    local account
    account=$(get_account_by_index "$i")
    ensure_ssh_key "$account"
  done
}

# _apply_install_hooks — cmd_apply's Step 4 body (issue #112), moved verbatim.
_apply_install_hooks() {
  apply_pre_commit_hook
  configure_global_hooks
}

# _apply_github_host_keys — cmd_apply's Step 1b body. The dry run stops here
# and not in ensure_github_known_hosts, which 'gas add' also needs for its SSH
# test.
_apply_github_host_keys() {
  local known_hosts_file="${GAS_SSH_KNOWN_HOSTS:-$HOME/.ssh/known_hosts}"
  if [[ "${GAS_DRY_RUN:-false}" != "true" ]]; then
    ensure_github_known_hosts
  elif ! github_host_key_is_pinned "$known_hosts_file"; then
    log_info "[dry-run] Would verify the github.com host keys and add them to $known_hosts_file"
  fi
}

# Apply a single account's identity to the current git repository.
# The argument may be either the account ID or the account's SSH alias.
# Sets local user.name/user.email and core.sshCommand, and rewrites the origin
# remote to use the SSH alias. If the alias is missing from ~/.ssh/config it is added,
# so this works even when the user has never run a system-wide apply.
apply_to_current_repo() {
  local key="$1"
  local dry_run="${GAS_DRY_RUN:-false}"

  # Issue #179: --dry-run previews the per-repo apply instead of applying it
  # for real. Issue #174 first refused the combination (before that the flag
  # was silently ignored here); the [dry-run] guards below replace the refusal
  # — every mutation this function would make is printed and nothing is
  # written. The shared rewriter honors GAS_DRY_RUN itself.
  local account
  account=$(get_account_by_id_or_alias "$key")
  if [[ -z "$account" ]]; then
    die "Account '$key' not found (looked up by id and ssh_alias)" "run 'gas list' to see the available accounts"
  fi

  if ! git rev-parse --git-dir >/dev/null 2>&1; then
    die "Not in a git repository" "run this command from inside the repository you want to configure"
  fi

  local repo_root
  repo_root=$(git rev-parse --show-toplevel)

  # Single jq projection: all fields in one call (F-PERF-003)
  parse_account_fields "$account"
  local id="$ACCT_ID" ssh_alias="$ACCT_SSH_ALIAS" ssh_key_path="$ACCT_SSH_KEY_PATH" git_name="$ACCT_GIT_NAME" git_email="$ACCT_GIT_EMAIL"

  echo
  if [[ "$dry_run" == "true" ]]; then
    log_info "[dry-run] Previewing account '$id' for repository: $repo_root"
  else
    log_info "Applying account '$id' to repository: $repo_root"
  fi
  echo

  # The step bodies live in the _apply_repo_* helpers below (issue #183) —
  # the same extraction #112 applied to cmd_apply — so this function stays
  # under the 80-line ceiling. The helpers re-read dry_run from the
  # GAS_DRY_RUN global (issue #110); nothing between parse_flags and these
  # calls mutates it, so it matches the local captured above.
  _apply_repo_ssh_alias "$id" "$ssh_alias" "$ssh_key_path"
  _apply_repo_git_identity "$repo_root" "$git_name" "$git_email" "$ssh_key_path"
  _apply_repo_origin_remote "$repo_root" "$ssh_alias"
  _apply_repo_summary "$repo_root" "$id" "$ssh_alias" "$git_name <$git_email>"
}

# _apply_repo_ssh_alias <id> <ssh_alias> <ssh_key_path> — apply_to_current_repo's
# Step 1/3 SSH-alias check/refresh and SSH-key existence warning (issue
# #183), moved verbatim so the per-repo apply function meets the 80-line
# ceiling #112 set for the command functions.
_apply_repo_ssh_alias() {
  local id="$1" ssh_alias="$2" ssh_key_path="$3"
  local dry_run="${GAS_DRY_RUN:-false}"

  # Make sure the SSH host alias resolves. Only rewrite ~/.ssh/config when
  # the alias is missing — avoids creating a backup on every invocation.
  log_info "Step 1/3: Checking SSH config..."
  if grep -q "^Host $ssh_alias\$" "$SSH_CONFIG" 2>/dev/null; then
    log_info "SSH alias '$ssh_alias' already present in $SSH_CONFIG"
  elif [[ "$dry_run" == "true" ]]; then
    log_info "[dry-run] Would refresh $SSH_CONFIG (SSH alias '$ssh_alias' missing)"
    # The refresh drops the old aliases from the managed block, and step 3 needs
    # to know which (issue #227). Same precheck as the real branch, but with its
    # own text: this path never asks.
    GAS_NO_PROMPT=true gas_ssh_managed_block_precheck >/dev/null 2>&1
    local removed
    while IFS= read -r removed; do
      [[ -z "$removed" ]] || log_info "[dry-run] Would remove alias '$removed' from the managed block (not in config.json)"
    done <<< "$GAS_REMOVED_SSH_ALIASES"
  else
    log_info "SSH alias '$ssh_alias' missing — refreshing $SSH_CONFIG"
    # Issue #110: this path is deliberately non-interactive (the historical
    # hard-coded "true" arg), so force GAS_NO_PROMPT for the call and
    # restore the caller's value afterwards.
    local saved_no_prompt="${GAS_NO_PROMPT:-false}"
    GAS_NO_PROMPT=true
    apply_ssh_config
    GAS_NO_PROMPT="$saved_no_prompt"
  fi

  if [[ -z "$ssh_key_path" ]]; then
    warn_no_ssh_key_path "$id"
    return 0
  fi

  # Warn (don't fail) if the SSH key file does not exist; the user can fix
  # this later by running `git-auto-switch apply` (system-wide) which will
  # generate the key.
  local expanded_key
  expanded_key=$(expand_path "$ssh_key_path")
  if [[ ! -f "$expanded_key" ]]; then
    log_warn "SSH key not found: $expanded_key"
    log_hint "run 'gas apply' without an account to generate the key"
  fi
}

# _apply_repo_git_identity <repo_root> <git_name> <git_email> <ssh_key_path> —
# apply_to_current_repo's Step 2/3 local Git identity (issue #183) and the SSH
# command that goes with it (issue #258).
_apply_repo_git_identity() {
  local repo_root="$1" git_name="$2" git_email="$3" ssh_key_path="$4"
  local dry_run="${GAS_DRY_RUN:-false}"

  # Set local Git identity for this repository.
  log_info "Step 2/3: Setting local Git identity..."
  if [[ "$dry_run" == "true" ]]; then
    log_info "[dry-run] Would set local Git identity: $git_name <$git_email>"
  else
    git -C "$repo_root" config user.name "$git_name"
    git -C "$repo_root" config user.email "$git_email"
    log_success "Set local Git identity: $git_name <$git_email>"
  fi
  set_repo_ssh_command "$repo_root" "$ssh_key_path"
}

# _apply_repo_origin_remote <repo_root> <ssh_alias> — apply_to_current_repo's
# Step 3/3 origin-remote normalization plus rewrite (issue #183), moved
# verbatim.
_apply_repo_origin_remote() {
  local repo_root="$1" ssh_alias="$2"
  local dry_run="${GAS_DRY_RUN:-false}"

  # Rewrite the origin remote to use the SSH host alias. If the remote
  # currently points at a different GitHub alias (e.g. user is switching from
  # 'personal' to 'work'), normalize it back to github.com first so the
  # shared rewriter can process it. The character class excludes '.', so
  # genuine github.com URLs never match this branch — they are passed
  # through to rewrite_repo_remotes which handles them directly. A dotless
  # host that is neither a configured gas alias nor mapped to github.com in
  # ~/.ssh/config may be a non-GitHub host and is left alone (issue #71
  # criterion 4).
  log_info "Step 3/3: Rewriting origin remote..."
  local origin_url
  origin_url=$(git -C "$repo_root" remote get-url origin 2>/dev/null || echo "")
  if [[ -n "$origin_url" && "$origin_url" =~ ^git@([a-zA-Z0-9_-]+):(.*)$ ]]; then
    local current_host="${BASH_REMATCH[1]}"
    if [[ "$current_host" != "$ssh_alias" ]] && host_is_github_alias "$current_host"; then
      if [[ "$dry_run" == "true" ]]; then
        log_info "[dry-run] Would normalize origin remote to git@github.com:${BASH_REMATCH[2]}"
      else
        git -C "$repo_root" remote set-url origin "git@github.com:${BASH_REMATCH[2]}"
      fi
    fi
  elif [[ -n "$origin_url" && "$origin_url" =~ ^ssh://git@([a-zA-Z0-9_-]+)/(.*)$ ]]; then
    # Same normalization for ssh:// remotes already pointing at some GitHub
    # alias: ssh://git@<alias>/path -> git@github.com:path so the shared
    # rewriter emits the canonical scp-style form. The host class excludes
    # '.', so ssh://git@github.com/... never matches and is handled by the
    # rewriter. Non-GitHub dotless hosts are left alone (issue #71).
    if [[ "${BASH_REMATCH[1]}" != "$ssh_alias" ]] && host_is_github_alias "${BASH_REMATCH[1]}"; then
      if [[ "$dry_run" == "true" ]]; then
        log_info "[dry-run] Would normalize origin remote to git@github.com:${BASH_REMATCH[2]}"
      else
        git -C "$repo_root" remote set-url origin "git@github.com:${BASH_REMATCH[2]}"
      fi
    fi
  fi
  # Issue #179: the shared rewriter reads GAS_DRY_RUN itself — in dry-run
  # apply_remote_rewrite prints the [dry-run] Old/New preview and sets nothing.
  rewrite_repo_remotes "$repo_root" "$ssh_alias"
}

# _apply_repo_summary <repo_root> <id> <ssh_alias> <identity> —
# apply_to_current_repo's closing summary (issue #183).
_apply_repo_summary() {
  local repo_root="$1" id="$2" ssh_alias="$3" identity="$4"
  local dry_run="${GAS_DRY_RUN:-false}"

  echo
  if [[ "$dry_run" == "true" ]]; then
    log_success "Dry-run complete — no changes made to $repo_root"
    echo
  else
    log_success "Applied '$id' to $repo_root"
    print_box "Summary" "Repository: $repo_root" "Account: $id" \
      "SSH alias: $ssh_alias" "Git identity: $identity"
    echo "Verify with:"
    echo "  git -C \"$repo_root\" config --local --get user.email"
    echo "  git -C \"$repo_root\" remote get-url origin"
    echo "  ssh -T git@$ssh_alias"
    echo
  fi
}
