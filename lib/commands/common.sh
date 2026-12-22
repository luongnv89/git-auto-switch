#!/usr/bin/env bash
# Shared helpers for the lib/commands/*.sh command functions (issue #112,
# F-CLEAN-005): parse_flags, run_steps, print_box and print_summary.
#
# The gas entry point sources every command module into one shell, so these
# helpers exist exactly once, here. Each command file sources this
# module itself, resolving its own directory, so the helpers also load when
# a bats test sources a command file directly. This file only defines
# functions — re-sourcing it is a no-op.

# parse_flags <command> "$@" — the shared flag-parse driver. The flags land in
# named globals (the issue #110 pattern) that the command function and its step
# helpers read.
# Per-invocation flags are reset on every call so one run never leaks into
# the next; the issue #110 apply globals keep their :- form so a value
# preset in the environment (e.g. the GAS_NO_PASSPHRASE=true test hook)
# still wins.
#
# Arguments are read left to right, and the first --help or bad argument
# decides (issue #214): help prints and sets GAS_HELP_SHOWN=true, so the
# caller must return without doing any work; a bad argument exits 2. Call it
# before load_state, so both work without a (valid) config.
parse_flags() {
  local cmd="$1" positionals=0
  shift
  GAS_HELP_SHOWN=false
  case "$cmd" in
    init|add|version)
      if [[ $# -gt 0 ]]; then
        _parse_other_arg "$cmd" "$1" "--help"
      fi
      ;;
    list|current)
      #   --json       print one JSON document instead of the table or record
      GAS_JSON=false
      while [[ $# -gt 0 ]]; do
        if [[ "$1" != "--json" ]]; then
          _parse_other_arg "$cmd" "$1" "--json, --help"
          return 0
        fi
        GAS_JSON=true
        shift
      done
      ;;
    remove|help|completion)
      # One optional argument: the account id, the command to explain, or the
      # shell. An empty one counts as given but selects the no-argument
      # behavior.
      local target=""
      while [[ $# -gt 0 ]]; do
        if [[ "$1" == -* || $positionals -gt 0 ]]; then
          _parse_other_arg "$cmd" "$1" "--help"
          return 0
        fi
        target="$1"
        positionals=1
        shift
      done
      case "$cmd" in
        remove) GAS_REMOVE_TARGET="$target" ;;
        help) GAS_HELP_TARGET="$target" ;;
        completion) GAS_COMPLETION_SHELL="$target" ;;
      esac
      ;;
    update)
      _parse_update_flags "$@"
      ;;
    audit)
      #   --fix, -f    also fix the issues found
      #   --json       print one JSON document instead of the table or records
      GAS_AUDIT_FIX=false
      GAS_JSON=false
      while [[ $# -gt 0 ]]; do
        case "$1" in
          --fix|-f)
            GAS_AUDIT_FIX=true
            ;;
          --json)
            GAS_JSON=true
            ;;
          *)
            _parse_other_arg audit "$1" "--fix, --json, --help"
            return 0
            ;;
        esac
        shift
      done
      ;;
    validate)
      # Optional flags:
      #   --check-ssh  run the SSH connection test without prompting
      #   --yes, -y    assume "yes" for optional prompts (runs the SSH test)
      #   --no-prompt  never prompt; skip optional interactive checks
      #   --json       print one JSON document instead of the box or records;
      #                never prompts either
      GAS_VALIDATE_CHECK_SSH=false
      GAS_VALIDATE_ASSUME_YES=false
      GAS_VALIDATE_NO_PROMPT=false
      GAS_JSON=false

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
          --json)
            GAS_JSON=true
            ;;
          *)
            _parse_other_arg validate "$1" "--check-ssh, --yes, --no-prompt, --json, --help"
            return 0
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
      #   --dry-run        preview every change without writing any (issue #227)
      # The first non-flag argument remains the account id/alias.
      # Issue #110 (F-CLEAN-003): the flags are the named globals declared in
      # lib/core/constants.sh — set once here, read by the applicators, never
      # threaded through positional string params. The :- init preserves a value
      # preset in the environment (e.g. the GAS_NO_PASSPHRASE=true test hook).
      GAS_NO_PASSPHRASE="${GAS_NO_PASSPHRASE:-false}"
      GAS_NO_PROMPT="${GAS_NO_PROMPT:-false}"
      GAS_DRY_RUN="${GAS_DRY_RUN:-false}"
      GAS_APPLY_TARGET=""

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
          *)
            if [[ "$1" == -* || $positionals -gt 0 ]]; then
              _parse_other_arg apply "$1" "--yes, --no-prompt, --no-passphrase, --dry-run, --help"
              return 0
            fi
            GAS_APPLY_TARGET="$1"
            positionals=1
            ;;
        esac
        shift
      done
      # An empty account, for example from an unset script variable, must not
      # turn into the system-wide apply that no argument means.
      if [[ $positionals -gt 0 && -z "$GAS_APPLY_TARGET" ]]; then
        die_usage "Empty account for 'apply': give an account id or SSH alias" "run 'gas apply --help' for usage"
      fi
      ;;
  esac
}

# _parse_update_flags "$@" — parse_flags for `gas update` (issue #224), the one
# command whose options take a value. An empty value is refused like a missing
# one: it comes from an unset script variable, not from a wish to clear a field.
_parse_update_flags() {
  local option positionals=0
  GAS_UPDATE_TARGET=""
  GAS_UPDATE_NAME=""
  GAS_UPDATE_GIT_NAME=""
  GAS_UPDATE_GIT_EMAIL=""
  GAS_UPDATE_ADD_WORKSPACES=()
  GAS_UPDATE_REMOVE_WORKSPACES=()
  local changes=0

  while [[ $# -gt 0 ]]; do
    option="$1"
    case "$option" in
      --name|--git-name|--git-email|--add-workspace|--remove-workspace)
        if [[ -z "${2:-}" || "$2" == -* ]]; then
          die_usage "Missing value for '$option'" "run 'gas update --help' for usage"
        fi
        case "$option" in
          --name) GAS_UPDATE_NAME="$2" ;;
          --git-name) GAS_UPDATE_GIT_NAME="$2" ;;
          --git-email) GAS_UPDATE_GIT_EMAIL="$2" ;;
          --add-workspace) GAS_UPDATE_ADD_WORKSPACES+=("$2") ;;
          --remove-workspace) GAS_UPDATE_REMOVE_WORKSPACES+=("$2") ;;
        esac
        changes=1
        shift
        ;;
      *)
        if [[ "$option" == -* || $positionals -gt 0 ]]; then
          _parse_other_arg update "$option" "--name, --git-name, --git-email, --add-workspace, --remove-workspace, --help"
          return 0
        fi
        GAS_UPDATE_TARGET="$option"
        positionals=1
        ;;
    esac
    shift
  done

  if [[ -z "$GAS_UPDATE_TARGET" ]]; then
    die_usage "Missing account for 'update': give an account id or SSH alias" "run 'gas update --help' for usage"
  fi
  if [[ $changes -eq 0 ]]; then
    die_usage "Nothing to update for '$GAS_UPDATE_TARGET': give at least one option" "run 'gas update --help' for usage"
  fi
}

# _parse_other_arg <command> <argument> <supported flags> — an argument the
# command's own arm does not accept: either a help request or a usage error.
_parse_other_arg() {
  local cmd="$1" arg="$2" supported="$3"
  local hint="run 'gas $cmd --help' for usage"
  case "$arg" in
    -h|--help)
      show_command_help "$cmd"
      GAS_HELP_SHOWN=true
      ;;
    -*)
      die_usage "Unknown option for '$cmd': $arg (supported: $supported)" "$hint"
      ;;
    *)
      die_usage "Unexpected extra argument for '$cmd': $arg" "$hint"
      ;;
  esac
}

# count_label <n> <noun> — prints "1 account" or "2 accounts" for a footer.
count_label() {
  if [[ "$1" -eq 1 ]]; then
    echo "$1 $2"
  else
    echo "$1 $2s"
  fi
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

# print_box <title> [<line> | --section <title>]... — a titled box on a
# terminal. A pipe gets the same text without the frame: each title on its own
# line, the lines under it indented. An empty section title only separates.
# Commands to copy do not belong in a box: a narrow one would break the line.
print_box() {
  local boxed=false
  if style_is_boxed; then boxed=true; fi
  echo
  if [[ "$boxed" == true ]]; then
    render_box_top "$1"
  else
    printf '%s\n' "$1"
  fi
  shift
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == "--section" ]]; then
      shift
      if [[ "$boxed" == true ]]; then
        render_box_divider "$1"
      else
        printf '%s\n' "$1"
      fi
    elif [[ "$boxed" == true ]]; then
      render_box_line "$1"
    else
      printf '  %s\n' "$(style_escape "$1")"
    fi
    shift
  done
  if [[ "$boxed" == true ]]; then
    render_box_bottom
  fi
  echo
}

# print_summary <command> [args...] — the shared output helper.
#   print_summary validate <errors> <warnings>
#   print_summary apply <account_count>
#   print_summary init
# Each renderer moved verbatim from its command function; the exit-code logic
# rides along, so the command function's last statement keeps its exact status.
print_summary() {
  local cmd="$1"
  shift
  case "$cmd" in
    validate)
      local errors="$1" warnings="$2"
      # On stderr: stdout holds only the checks.
      local counts
      counts="$(count_label "$errors" error), $(count_label "$warnings" warning)"
      if [[ $errors -eq 0 ]]; then
        _log_line 2 low "$(style_glyph ok)" "" "Validation passed: $counts"
        return 0
      fi
      log_error "Validation failed: $counts"
      log_hint "run 'gas apply' to fix configuration issues"
      return 1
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
      local lines=()
      if [[ "$ssh_kept" == true ]]; then
        lines+=("SSH config kept: existing managed block preserved (interactive decline; nothing installed)")
      else
        lines+=("SSH config updated with $account_count host alias(es)")
      fi
      if [[ "$git_kept" == true ]]; then
        lines+=("Git includeIf block kept: existing managed block preserved (interactive decline; nothing installed)")
      else
        lines+=("Git includeIf blocks configured for $account_count workspace(s)")
      fi
      lines+=("Pre-commit hook installed at $HOOKS_DIR/pre-commit")
      # Issue #70 criterion 4: the final summary lists every removed alias and
      # workspace, not only the mid-run warnings.
      if [[ -n "${GAS_REMOVED_SSH_ALIASES:-}" ]]; then
        lines+=(--section "Removed SSH aliases no longer in config.json")
        while IFS= read -r removed_alias; do
          if [[ -n "$removed_alias" ]]; then lines+=("- $removed_alias"); fi
        done <<< "$GAS_REMOVED_SSH_ALIASES"
      fi
      if [[ -n "${GAS_REMOVED_GIT_WORKSPACES:-}" ]]; then
        lines+=(--section "Removed workspaces no longer in config.json")
        while IFS= read -r removed_ws; do
          if [[ -n "$removed_ws" ]]; then lines+=("- $removed_ws"); fi
        done <<< "$GAS_REMOVED_GIT_WORKSPACES"
      fi
      print_box "Summary" "${lines[@]}"
      echo "Test SSH connections with:"
      local ssh_alias
      while IFS= read -r ssh_alias; do
        echo "  ssh -T git@$ssh_alias"
      done <<< "$(echo "$STATE_JSON" | jq -r '.accounts[].ssh_alias // empty')"
      echo
      ;;
    init)
      echo
      log_success "Initialization complete!"
      print_box "Quick reference" \
        "gas list      - Show all accounts" \
        "gas add       - Add a new account" \
        "gas update    - Change an account" \
        "gas remove    - Remove an account" \
        "gas audit     - Check for identity issues" \
        "gas validate  - Validate configuration" \
        --section "" "Config saved to: $CONFIG_FILE"
      ;;
  esac
}
