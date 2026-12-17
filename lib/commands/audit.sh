#!/usr/bin/env bash
# Audit repositories for identity issues

cmd_audit() {
  local fix_mode=false
  if [[ "${1:-}" == "--fix" || "${1:-}" == "-f" ]]; then
    fix_mode=true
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

  echo
  echo "========================================"
  echo "  Repository Audit"
  echo "========================================"
  echo

  local total_repos=0
  local issues=0
  local failed_repos=0

  # Build the list of all configured SSH aliases for unknown-alias detection
  # (issue #71) from the cached account projections — no per-account jq fork
  # (issue #121); load_state has already warmed the projection cache.
  local all_aliases=""
  local a
  for ((a=0; a<account_count; a++)); do
    read_account_fields "$a"
    all_aliases+="$ACCT_SSH_ALIAS"$'\n'
  done

  for ((i=0; i<account_count; i++)); do
    # Single jq projection: all fields + workspaces in one call (F-PERF-003)
    read_account_fields "$i"
    local name="$ACCT_NAME" ssh_alias="$ACCT_SSH_ALIAS" git_email="$ACCT_GIT_EMAIL"

    echo
    log_info "Auditing account: $name"

    # Process all workspaces for this account
    local workspaces_count=${#ACCT_WORKSPACES[@]}

    for ((j=0; j<workspaces_count; j++)); do
      local workspace="${ACCT_WORKSPACES[$j]}"

      local expanded_workspace
      expanded_workspace=$(expand_path "$workspace")

      log_info "  Workspace: $workspace"

      if [[ ! -d "$expanded_workspace" ]]; then
        log_warn "  Workspace directory does not exist"
        continue
      fi

      # Find repositories
      local repos
      repos=$(find_git_repos "$workspace")

      if [[ -z "$repos" ]]; then
        log_info "  No repositories found"
        continue
      fi

      # Issue #116: in fix mode, pre-compute this workspace's access-probe
      # verdicts in bounded parallel batches so the per-repo fixes below
      # never block on serial ls-remote round trips.
      if [[ "$fix_mode" == true ]]; then
        gas_prime_probe_verdicts "$repos" "$ssh_alias"
      fi

      while IFS= read -r repo; do
        ((total_repos++)) || true

        # Issue #74: respect .gas-exclude — skip excluded repos entirely
        if repo_is_excluded "$repo"; then
          log_info "Skipped excluded repository: $repo (.gas-exclude present)"
          continue
        fi

        # $PWD instead of $(pwd) (issue #121): same logical cwd, no fork.
        local current_dir="$PWD"

        if ! cd "$repo"; then
          log_warn "Cannot access repository: $repo (skipping)"
          ((failed_repos++)) || true
          continue
        fi

        # Check email configuration
        local repo_email
        repo_email=$(git config user.email 2>/dev/null || echo "")

        # Check remote URL
        local origin_url
        origin_url=$(git remote get-url origin 2>/dev/null || echo "")

        local email_ok=true
        local remote_ok=true

        # Validate email
        if [[ -z "$repo_email" ]]; then
          email_ok=false
        elif [[ "$repo_email" != "$git_email" ]]; then
          email_ok=false
        fi

        # Validate remote (should use SSH alias)
        if [[ -n "$origin_url" ]]; then
          if [[ "$origin_url" != *"$ssh_alias"* ]]; then
            if [[ "$origin_url" == *"github.com"* ]]; then
              remote_ok=false
            else
              # Issue #71: detect remotes using an unknown/renamed alias
              local unknown_alias
              unknown_alias=$(unknown_alias_in_remote "$origin_url" "$all_aliases")
              if [[ -n "$unknown_alias" ]]; then
                remote_ok=false
                # Stash for reporting
                origin_url="$origin_url [unknown alias: $unknown_alias]"
              fi
            fi
          fi
        fi

        # Report and optionally fix issues
        if [[ "$email_ok" == false || "$remote_ok" == false ]]; then
          ((issues++)) || true
          echo
          log_warn "Issues in: $repo"

          if [[ "$email_ok" == false ]]; then
            echo "  Email:"
            echo "    Expected: $git_email"
            echo "    Actual:   ${repo_email:-<not set>}"
            if [[ "$fix_mode" == true ]]; then
              # Remove local user.email to let includeIf take over
              git config --unset user.email 2>/dev/null || true
              log_success "  Fixed: Removed local user.email (will use global includeIf)"
            fi
          fi

          if [[ "$remote_ok" == false ]]; then
            echo "  Remote:"
            echo "    Expected alias: $ssh_alias"
            echo "    Actual URL:     $origin_url"
            if [[ "$fix_mode" == true ]]; then
              # Rewrite remote to use SSH alias (leaves non-GitHub hosts and
              # repos the account cannot access unchanged — issue #71/#74)
              rewrite_repo_remotes "$repo" "$ssh_alias"
              if [[ "${GAS_REWRITE_RESULT:-}" == "rewritten" ]]; then
                log_success "  Fixed: Rewrote remote to use $ssh_alias"
              else
                log_warn "  Not fixed: remote left unchanged (${GAS_REWRITE_RESULT:-unchanged})"
              fi
            fi
          fi
        fi

        if ! cd "$current_dir"; then
          log_warn "Failed to return to directory: $current_dir after auditing $repo"
          ((failed_repos++)) || true
          continue
        fi
      done <<< "$repos"
    done
  done

  # Summary
  echo
  echo "========================================"
  echo "Audit Summary"
  echo "========================================"
  echo "  Total repositories: $total_repos"
  echo "  Issues found: $issues"
  echo "  Failed to audit: $failed_repos"

  if [[ $failed_repos -gt 0 ]]; then
    echo
    log_warn "Failed to audit $failed_repos repo(s)"
  fi

  if [[ $issues -gt 0 || $failed_repos -gt 0 ]]; then
    echo
    if [[ "$fix_mode" == true ]]; then
      log_success "Fixed $issues issue(s)"
    else
      echo "To fix issues, run:"
      echo "  git-auto-switch audit --fix"
    fi
    return 1
  else
    log_success "All repositories are correctly configured!"
    return 0
  fi
}
