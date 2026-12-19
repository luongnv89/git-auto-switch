#!/usr/bin/env bash
# Shared helpers for the lib/commands/*.sh command functions (issue #112,
# F-CLEAN-005): parse_flags, run_steps and print_summary.
#
# The gas entry point sources every command module into one shell, so these
# three helpers exist exactly once, here. Each command file sources this
# module itself, resolving its own directory, so the helpers also load when
# a bats test sources a command file directly. This file only defines
# functions — re-sourcing it is a no-op.

# parse_flags <command> "$@" — the shared flag-parse driver. Each command's
# flag loop moved here verbatim; the flags land in named globals (the issue
# #110 pattern) that the command function and its step helpers read.
# Per-invocation flags are reset on every call so one run never leaks into
# the next; the issue #110 apply globals keep their :- form so a value
# preset in the environment (e.g. the GAS_NO_PASSPHRASE=true test hook)
# still wins.
parse_flags() {
  local cmd="$1"
  shift
  case "$cmd" in
    audit)
      #   --fix, -f    also fix the issues found
      GAS_AUDIT_FIX=false
      if [[ "${1:-}" == "--fix" || "${1:-}" == "-f" ]]; then
        GAS_AUDIT_FIX=true
      fi
      ;;
    validate)
      # Optional flags:
      #   --check-ssh  run the SSH connection test without prompting
      #   --yes, -y    assume "yes" for optional prompts (runs the SSH test)
      #   --no-prompt  never prompt; skip optional interactive checks
      GAS_VALIDATE_CHECK_SSH=false
      GAS_VALIDATE_ASSUME_YES=false
      GAS_VALIDATE_NO_PROMPT=false

      while [[ $# -gt 0 ]]; do
        case "$1" in
          --check-ssh)
            GAS_VALIDATE_CHECK_SSH=true
            ;;
          --yes|-y)
            GAS_VALIDATE_ASSUME_YES=true
            ;;
          --no-prompt)
            GAS_VALIDATE_NO_PROMPT=true
            ;;
          *)
            die "Unknown option for 'validate': $1 (supported: --check-ssh, --yes, --no-prompt)"
            ;;
        esac
        shift
      done
      ;;
    apply)
      # Parse flags.
      #   --no-passphrase  explicitly opts out of encrypted-key creation for any
      #                    keys generated during this run (logged by ensure_ssh_key)
      #   --yes, -y        non-interactive: never pause for confirmation
      #   --no-prompt      never prompt (same effect as --yes for apply)
      #   --dry-run        preview remote changes without applying them (issue #74)
      # The first non-flag argument remains the account id/alias.
      # Issue #110 (F-CLEAN-003): the flags are the named globals declared in
      # lib/core/constants.sh — set once here, read by the applicators, never
      # threaded through positional string params. The :- init preserves a value
      # preset in the environment (e.g. the GAS_NO_PASSPHRASE=true test hook).
      GAS_NO_PASSPHRASE="${GAS_NO_PASSPHRASE:-false}"
      GAS_NO_PROMPT="${GAS_NO_PROMPT:-false}"
      GAS_DRY_RUN="${GAS_DRY_RUN:-false}"
      GAS_APPLY_TARGET=""
      GAS_APPLY_HELP_SHOWN=false

      while [[ $# -gt 0 ]]; do
        case "$1" in
          --no-passphrase)
            GAS_NO_PASSPHRASE="true"
            ;;
          --yes|-y|--no-prompt)
            GAS_NO_PROMPT="true"
            ;;
          --dry-run)
            GAS_DRY_RUN="true"
            ;;
          -h|--help)
            show_help
            GAS_APPLY_HELP_SHOWN=true
            return 0
            ;;
          --*)
            die "Unknown option for 'apply': $1 (supported: --yes, --no-prompt, --no-passphrase, --dry-run)"
            ;;
          *)
            if [[ -n "$GAS_APPLY_TARGET" ]]; then
              die "Unexpected extra argument for 'apply': $1"
            fi
            GAS_APPLY_TARGET="$1"
            ;;
        esac
        shift
      done
      ;;
  esac
}

# run_steps <total> <n> <description> <command> [args...] — the shared
# numbered-step runner. Emits the "Step n/total: description" log line the
# command orchestrations used to print inline, then runs the step command.
# Step bodies live in the command files as uniquely named functions (one
# shell namespace across all sourced modules).
run_steps() {
  local total="$1" n="$2" description="$3"
  shift 3
  log_info "Step $n/$total: $description"
  "$@"
}

# print_summary <command> [args...] — the shared output helper.
#   print_summary banner <title>              the ==== banner block
#   print_summary audit <total> <issues> <failed> <fix_mode>
#   print_summary validate <errors> <warnings>
#   print_summary apply <account_count>
#   print_summary init
# Each renderer moved verbatim from its command function; the exit-code logic
# rides along, so the command function's last statement keeps its exact status.
print_summary() {
  local cmd="$1"
  shift
  case "$cmd" in
    banner)
      local title="$1"
      echo
      echo "========================================"
      echo "  $title"
      echo "========================================"
      echo
      ;;
    audit)
      local total_repos="$1" issues="$2" failed_repos="$3" fix_mode="$4"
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
      ;;
    validate)
      local errors="$1" warnings="$2"
      echo
      echo "========================================"
      if [[ $errors -eq 0 ]]; then
        log_success "Validation passed: $errors errors, $warnings warnings"
      else
        log_error "Validation failed: $errors errors, $warnings warnings"
        echo
        echo "Run 'git-auto-switch apply' to fix configuration issues"
        return 1
      fi

      return 0
      ;;
    apply)
      local account_count="$1"
      # Issue #166: a block kept on interactive decline is reported as kept,
      # never as updated. The :- guards keep this set -u safe when the summary
      # is rendered outside a cmd_apply run.
      local ssh_kept="${GAS_SSH_BLOCK_KEPT:-false}"
      local git_kept="${GAS_GIT_BLOCK_KEPT:-false}"
      echo
      if [[ "$ssh_kept" == true || "$git_kept" == true ]]; then
        log_warn "Configuration apply finished with kept managed block(s) — see the summary below"
      else
        log_success "Configuration applied successfully!"
      fi
      echo
      echo "Summary:"
      if [[ "$ssh_kept" == true ]]; then
        echo "  - SSH config kept: existing managed block preserved (interactive decline; nothing installed)"
      else
        echo "  - SSH config updated with $account_count host alias(es)"
      fi
      if [[ "$git_kept" == true ]]; then
        echo "  - Git includeIf block kept: existing managed block preserved (interactive decline; nothing installed)"
      else
        echo "  - Git includeIf blocks configured for $account_count workspace(s)"
      fi
      echo "  - Pre-commit hook installed at $HOOKS_DIR/pre-commit"
      # Issue #70 criterion 4: the final summary lists every removed alias and
      # workspace, not only the mid-run warnings.
      if [[ -n "${GAS_REMOVED_SSH_ALIASES:-}" ]]; then
        echo "  - Removed SSH aliases no longer in config.json:"
        while IFS= read -r removed_alias; do
          if [[ -n "$removed_alias" ]]; then echo "      - $removed_alias"; fi
        done <<< "$GAS_REMOVED_SSH_ALIASES"
      fi
      if [[ -n "${GAS_REMOVED_GIT_WORKSPACES:-}" ]]; then
        echo "  - Removed workspaces no longer in config.json:"
        while IFS= read -r removed_ws; do
          if [[ -n "$removed_ws" ]]; then echo "      - $removed_ws"; fi
        done <<< "$GAS_REMOVED_GIT_WORKSPACES"
      fi
      echo
      echo "Test SSH connections with:"
      local ssh_alias
      while IFS= read -r ssh_alias; do
        echo "  ssh -T git@$ssh_alias"
      done <<< "$(echo "$STATE_JSON" | jq -r '.accounts[].ssh_alias // empty')"
      echo
      ;;
    init)
      echo
      echo "========================================"
      log_success "Initialization complete!"
      echo "========================================"
      echo
      echo "Quick reference:"
      echo "  gas list      - Show all accounts"
      echo "  gas add       - Add a new account"
      echo "  gas remove    - Remove an account"
      echo "  gas audit     - Check for identity issues"
      echo "  gas validate  - Validate configuration"
      echo
      echo "Config saved to: $CONFIG_FILE"
      echo
      ;;
  esac
}
