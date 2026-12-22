#!/usr/bin/env bats

load test_helper

# Mirror the entry point: router + every command module it can dispatch to.
setup_router() {
  source "$PROJECT_ROOT/lib/cli/help.sh"
  source "$PROJECT_ROOT/lib/cli/router.sh"
  local cmd
  for cmd in init add update remove list apply validate audit current completion; do
    source "$PROJECT_ROOT/lib/commands/$cmd.sh"
  done
}

@test "router shows help when invoked without arguments" {
  setup_router

  run route_command
  [ "$status" -eq 0 ]
  [[ "$output" == *"USAGE:"* ]]
}

@test "router shows help for help, --help and -h" {
  setup_router

  run route_command help
  [ "$status" -eq 0 ]
  [[ "$output" == *"COMMANDS:"* ]]

  run route_command --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"COMMANDS:"* ]]

  run route_command -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"COMMANDS:"* ]]
}

@test "router prints the version for version, --version and -v" {
  setup_router

  run route_command version
  [ "$status" -eq 0 ]
  [[ "$output" == *"git-auto-switch version"* ]]

  run route_command --version
  [ "$status" -eq 0 ]
  [[ "$output" == *"git-auto-switch version"* ]]

  run route_command -v
  [ "$status" -eq 0 ]
  [[ "$output" == *"git-auto-switch version"* ]]
}

@test "an unknown command exits 2 with a hint on stderr and nothing on stdout (issue #214)" {
  local args
  for args in "nope" "nope --help" "help nope"; do
    # shellcheck disable=SC2086  # split on purpose
    run_gas $args
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [[ "$stderr" == *"error: Unknown command: nope"* ]]
    [[ "$stderr" == *"hint: run 'gas help' to list the commands, or 'gas <cmd> --help' for one command"* ]]
  done
}

@test "control characters in an unknown command or flag are escaped" {
  local esc=$'\033'
  run_gas "--b${esc}[31m"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *'Unknown command: --b\x1B[31m'* ]]
  [[ "$stderr" != *"$esc"* ]]

  run_gas list "--b${esc}[31m"
  [ "$status" -eq 2 ]
  [[ "$stderr" == *"Unknown option for 'list': --b\\x1B[31m"* ]]
  [[ "$stderr" != *"$esc"* ]]
}

@test "gas help <cmd> prints the same text as gas <cmd> --help (issue #214)" {
  local cmd from_help
  for cmd in init add update remove list apply validate audit current completion version help ls check whoami; do
    run_gas help "$cmd"
    [ "$status" -eq 0 ]
    from_help="$output"
    run_gas "$cmd" --help
    [ "$status" -eq 0 ]
    [ "$output" = "$from_help" ]
  done
}

@test "gas help <alias> prints the help of the command it stands for (issue #214)" {
  local pair
  for pair in ls:list check:validate whoami:current; do
    run_gas help "${pair%%:*}"
    [ "$status" -eq 0 ]
    [[ "$output" == "USAGE:"$'\n'"  gas ${pair#*:}"* ]]
    [[ "$output" == *"ALIASES:"$'\n'"  gas ${pair%%:*}"* ]]
  done
}

@test "help and version reject unknown flags and extra arguments (issue #214)" {
  run_gas help list extra
  assert_usage_error help "Unexpected extra argument for 'help': extra"
  run_gas help --bogus
  assert_usage_error help "Unknown option for 'help': --bogus"
  run_gas version --bogus
  assert_usage_error version "Unknown option for 'version': --bogus"
  run_gas version extra
  assert_usage_error version "Unexpected extra argument for 'version': extra"
}

@test "an empty command or help topic shows the global help" {
  run_gas ""
  [ "$status" -eq 0 ]
  [[ "$output" == *"COMMANDS:"* ]]

  run_gas help ""
  [ "$status" -eq 0 ]
  [[ "$output" == *"COMMANDS:"* ]]
}

@test "router dispatches list to cmd_list" {
  create_test_state
  save_state
  setup_router

  run route_command list
  [ "$status" -eq 0 ]
  [[ "$output" == "personal"$'\t'"Personal"$'\t'* ]]
}

@test "router dispatches the ls alias to cmd_list" {
  create_test_state
  save_state
  setup_router

  run route_command ls
  [ "$status" -eq 0 ]
  [[ "$output" == "personal"$'\t'"Personal"$'\t'* ]]
}

@test "router dispatches whoami to cmd_current" {
  create_test_state
  save_state
  setup_router

  mkdir -p "$HOME/workspace/personal/project1"
  cd "$HOME/workspace/personal/project1"

  run route_command whoami
  [ "$status" -eq 0 ]
  [[ "$output" == "id"$'\t'"personal"* ]]
}

@test "router dispatches check to cmd_validate" {
  create_test_state
  save_state
  setup_router

  run route_command check <<< "n"
  [ "$status" -eq 1 ]
  [[ "$output" == "state"$'\t'"ok"$'\t'"gas config"* ]]
}

@test "router dispatches init to cmd_init" {
  create_test_state
  save_state
  setup_router

  # Existing config: decline the reinitialize prompt to prove dispatch.
  run route_command init <<< "n"
  [ "$status" -eq 0 ]
  [[ "$output" == *"already exists"* ]]
}
