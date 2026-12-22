#!/usr/bin/env bash
# Command router

route_command() {
  _resolve_command "${1:-help}"
  shift 2>/dev/null || true

  case "$GAS_COMMAND" in
    init)
      cmd_init "$@"
      ;;
    add)
      cmd_add "$@"
      ;;
    update)
      cmd_update "$@"
      ;;
    remove)
      cmd_remove "$@"
      ;;
    list)
      cmd_list "$@"
      ;;
    apply)
      cmd_apply "$@"
      ;;
    validate)
      cmd_validate "$@"
      ;;
    audit)
      cmd_audit "$@"
      ;;
    current)
      cmd_current "$@"
      ;;
    completion)
      cmd_completion "$@"
      ;;
    version)
      parse_flags version "$@"
      if [[ "$GAS_HELP_SHOWN" != true ]]; then
        show_version
      fi
      ;;
    help)
      _route_help "$@"
      ;;
    *)
      _die_unknown_command "$GAS_COMMAND"
      ;;
  esac
}

# _resolve_command <name> — sets GAS_COMMAND to the command an alias stands
# for, or to any other name unchanged, so `gas <alias>` and `gas help <alias>`
# agree.
_resolve_command() {
  case "$1" in
    ls) GAS_COMMAND="list" ;;
    check) GAS_COMMAND="validate" ;;
    whoami) GAS_COMMAND="current" ;;
    --version|-v) GAS_COMMAND="version" ;;
    --help|-h) GAS_COMMAND="help" ;;
    *) GAS_COMMAND="$1" ;;
  esac
}

# _route_help [command] — `gas help [command]`: the global help, or the same
# text as `gas <command> --help`.
_route_help() {
  parse_flags help "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  _resolve_command "$GAS_HELP_TARGET"
  case "$GAS_COMMAND" in
    "")
      show_help
      ;;
    init|add|update|remove|list|apply|validate|audit|current|completion|version|help)
      show_command_help "$GAS_COMMAND"
      ;;
    *)
      _die_unknown_command "$GAS_COMMAND"
      ;;
  esac
}

_die_unknown_command() {
  die_usage "Unknown command: $1" \
    "run 'gas help' to list the commands, or 'gas <cmd> --help' for one command"
}
