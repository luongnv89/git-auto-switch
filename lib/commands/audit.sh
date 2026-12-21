#!/usr/bin/env bash
# Audit repositories for identity issues

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

cmd_audit() {
  parse_flags audit "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  # Check if initialized
  if ! load_state; then
    die "Not initialized. Run 'git-auto-switch init' first."
  fi

  local account_count
  account_count=$(get_account_count)

  if [[ $account_count -eq 0 ]]; then
    log_warn "No accounts configured"
    return 0
  fi

  print_summary banner "Repository Audit"

  # Counters the per-repo step increments: named globals reset per invocation
  # (issue #112), the same collector pattern as GAS_REMOVED_* in cmd_apply.
  GAS_AUDIT_TOTAL=0
  GAS_AUDIT_ISSUES=0
  GAS_AUDIT_FAILED=0

  _audit_collect_aliases "$account_count"

  for ((i=0; i<account_count; i++)); do
    # Single jq projection: all fields + workspaces in one call (F-PERF-003)
    read_account_fields "$i"
    local name="$ACCT_NAME" ssh_alias="$ACCT_SSH_ALIAS" git_email="$ACCT_GIT_EMAIL"

    echo
    log_info "Auditing account: $name"

    # Process all workspaces for this account
    local workspaces_count=${#ACCT_WORKSPACES[@]}

    for ((j=0; j<workspaces_count; j++)); do
      _audit_workspace "${ACCT_WORKSPACES[$j]}" "$ssh_alias" "$git_email"
    done
  done

  print_summary audit "$GAS_AUDIT_TOTAL" "$GAS_AUDIT_ISSUES" "$GAS_AUDIT_FAILED" "${GAS_AUDIT_FIX:-false}"
}

# _audit_collect_aliases <account_count> — build the list of all configured
# SSH aliases for unknown-alias detection (issue #71) into
# GAS_AUDIT_ALL_ALIASES (issue #112): moved out of cmd_audit verbatim, from
# the cached account projections — no per-account jq fork (issue #121);
# load_state has already warmed the projection cache.
_audit_collect_aliases() {
  local account_count="$1" a
  GAS_AUDIT_ALL_ALIASES=""
  for ((a=0; a<account_count; a++)); do
    read_account_fields "$a"
    GAS_AUDIT_ALL_ALIASES+="$ACCT_SSH_ALIAS"$'\n'
  done
}

# _audit_workspace <workspace> <ssh_alias> <git_email> — audit every repository
# inside one workspace (issue #113): the per-workspace body of cmd_audit's
# loop, moved so the command stays at nesting ≤ 3 (loop `continue` becomes
# `return 0`, the same transformation issue #112 applied to _audit_repo).
_audit_workspace() {
  local workspace="$1" ssh_alias="$2" git_email="$3"

  local expanded_workspace
  expanded_workspace=$(expand_path "$workspace")

  log_info "  Workspace: $workspace"

  if [[ ! -d "$expanded_workspace" ]]; then
    log_warn "  Workspace directory does not exist"
    return 0
  fi

  # Find repositories
  local repos
  repos=$(find_git_repos "$workspace")

  if [[ -z "$repos" ]]; then
    log_info "  No repositories found"
    return 0
  fi

  # Issue #116: in fix mode, pre-compute this workspace's access-probe
  # verdicts in bounded parallel batches so the per-repo fixes below
  # never block on serial ls-remote round trips.
  if [[ "${GAS_AUDIT_FIX:-false}" == true ]]; then
    gas_prime_probe_verdicts "$repos" "$ssh_alias"
  fi

  local repo
  while IFS= read -r repo; do
    _audit_repo "$repo" "$ssh_alias" "$git_email" "${GAS_AUDIT_ALL_ALIASES:-}"
  done <<< "$repos"
}

# _audit_repo <repo> <ssh_alias> <git_email> <all_aliases> — one repository's
# audit step (issue #112): the per-repo body of cmd_audit's repo loop, moved
# verbatim (loop `continue` becomes `return 0`). The counters are the
# GAS_AUDIT_* globals cmd_audit resets per invocation.
_audit_repo() {
  local repo="$1" ssh_alias="$2" git_email="$3" all_aliases="$4"

  ((GAS_AUDIT_TOTAL++)) || true

  # Issue #74: respect .gas-exclude — skip excluded repos entirely
  if repo_is_excluded "$repo"; then
    log_info "Skipped excluded repository: $repo (.gas-exclude present)"
    return 0
  fi

  # $PWD instead of $(pwd) (issue #121): same logical cwd, no fork.
  local current_dir="$PWD"

  if ! cd "$repo"; then
    log_warn "Cannot access repository: $repo (skipping)"
    ((GAS_AUDIT_FAILED++)) || true
    return 0
  fi

  # Check email configuration
  local repo_email
  repo_email=$(git config user.email 2>/dev/null || echo "")

  # Check remote URL
  local origin_url
  origin_url=$(git remote get-url origin 2>/dev/null || echo "")

  local email_ok=true

  # Validate email
  if [[ -z "$repo_email" ]]; then
    email_ok=false
  elif [[ "$repo_email" != "$git_email" ]]; then
    email_ok=false
  fi

  # Validate remote (should use SSH alias)
  _audit_check_remote "$origin_url" "$ssh_alias" "$all_aliases"
  local remote_ok="$GAS_AUDIT_REMOTE_OK"
  origin_url="$GAS_AUDIT_ORIGIN_URL"

  # Report and optionally fix issues
  if [[ "$email_ok" == false || "$remote_ok" == false ]]; then
    ((GAS_AUDIT_ISSUES++)) || true
    echo
    log_warn "Issues in: $repo"

    if [[ "$email_ok" == false ]]; then
      _audit_report_email "$repo_email" "$git_email"
    fi

    if [[ "$remote_ok" == false ]]; then
      _audit_report_remote "$repo" "$ssh_alias" "$origin_url"
    fi
  fi

  if ! cd "$current_dir"; then
    log_warn "Failed to return to directory: $current_dir after auditing $repo"
    ((GAS_AUDIT_FAILED++)) || true
    return 0
  fi
}

# _audit_check_remote <origin_url> <ssh_alias> <all_aliases> — validate one
# repo's origin URL against the account's SSH alias (issue #113: moved out of
# _audit_repo's nested branches, early-return guards). Bash returns one status,
# so the two results ride the named globals the same way GAS_REWRITE_RESULT
# does: GAS_AUDIT_REMOTE_OK (true/false) and GAS_AUDIT_ORIGIN_URL (the URL,
# carrying the "[unknown alias: X]" stash when issue #71 detected one).
_audit_check_remote() {
  local origin_url="$1" ssh_alias="$2" all_aliases="$3"
  GAS_AUDIT_REMOTE_OK=true
  GAS_AUDIT_ORIGIN_URL="$origin_url"

  if [[ -z "$origin_url" ]]; then
    return 0
  fi
  # Same exact-host match as rewrite_repo_remotes: an alias that only appears
  # inside another host or in the path is not this account's remote.
  if [[ "$origin_url" == "git@$ssh_alias:"* || "$origin_url" == "ssh://git@$ssh_alias/"* ]]; then
    return 0
  fi
  if [[ "$origin_url" == *"github.com"* ]]; then
    GAS_AUDIT_REMOTE_OK=false
    return 0
  fi

  # Issue #71: detect remotes using any other GitHub alias. Only this
  # account's alias counts as known here, so another account's is reported too.
  # The helper returns 1 when there is none; || true keeps set -e from ending
  # the audit there.
  local other_alias
  other_alias=$(unknown_alias_in_remote "$origin_url" "$ssh_alias" || true)
  if [[ -z "$other_alias" ]]; then
    return 0
  fi
  GAS_AUDIT_REMOTE_OK=false
  if ! gas_alias_list_contains "$all_aliases" "$other_alias"; then
    # Stash for reporting
    GAS_AUDIT_ORIGIN_URL="$origin_url [unknown alias: $other_alias]"
  fi
}

# _audit_report_email <repo_email> <git_email> — print one repo's email
# mismatch report and, in fix mode, remove the local user.email so the global
# includeIf takes over (issue #113: moved out of _audit_repo verbatim; runs in
# the repo directory _audit_repo cd'd into).
_audit_report_email() {
  local repo_email="$1" git_email="$2"
  echo "  Email:"
  echo "    Expected: $git_email"
  echo "    Actual:   ${repo_email:-<not set>}"
  if [[ "${GAS_AUDIT_FIX:-false}" == true ]]; then
    # Remove local user.email to let includeIf take over
    git config --unset user.email 2>/dev/null || true
    log_success "  Fixed: Removed local user.email (will use global includeIf)"
  fi
}

# _audit_report_remote <repo> <ssh_alias> <origin_url> — print one repo's
# remote mismatch report and, in fix mode, rewrite the remote to the SSH alias
# (issue #113: moved out of _audit_repo verbatim, early-return guard for the
# report-only path).
_audit_report_remote() {
  local repo="$1" ssh_alias="$2" origin_url="$3"
  echo "  Remote:"
  echo "    Expected alias: $ssh_alias"
  echo "    Actual URL:     $origin_url"
  if [[ "${GAS_AUDIT_FIX:-false}" != true ]]; then
    return 0
  fi
  # Rewrite remote to use SSH alias (leaves non-GitHub hosts and
  # repos the account cannot access unchanged — issue #71/#74)
  rewrite_repo_remotes "$repo" "$ssh_alias"
  if [[ "${GAS_REWRITE_RESULT:-}" == "rewritten" ]]; then
    log_success "  Fixed: Rewrote remote to use $ssh_alias"
  else
    log_warn "  Not fixed: remote left unchanged (${GAS_REWRITE_RESULT:-unchanged})"
  fi
}
