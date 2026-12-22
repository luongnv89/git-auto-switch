#!/usr/bin/env bash
# Print a shell completion script

# Shared command helpers (parse_flags), resolved from this file's own location
# (two levels up = install root), like the other command files.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

# cmd_completion <bash|zsh|fish> — prints completions/gas.<shell>. It often
# runs from a shell startup file, so it needs neither a config nor jq.
cmd_completion() {
  parse_flags completion "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  local hint="run 'gas completion --help' for usage"
  case "$GAS_COMPLETION_SHELL" in
    bash|zsh|fish)
      ;;
    "")
      die_usage "Missing shell for 'completion' (supported: bash, zsh, fish)" "$hint"
      ;;
    *)
      die_usage "Unknown shell for 'completion': $GAS_COMPLETION_SHELL (supported: bash, zsh, fish)" "$hint"
      ;;
  esac

  local script="$_GAS_REPO_ROOT/completions/gas.$GAS_COMPLETION_SHELL"
  if [[ ! -r "$script" ]]; then
    die "Completion script not found: $script" "reinstall git-auto-switch"
  fi
  cat "$script"
}
