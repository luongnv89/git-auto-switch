#!/usr/bin/env bats

load test_helper

setup_help() {
  source "$PROJECT_ROOT/lib/cli/help.sh"
}

@test "help output documents every router command" {
  setup_help

  run show_help
  [ "$status" -eq 0 ]
  [[ "$output" == *"USAGE:"* ]]
  [[ "$output" == *"COMMANDS:"* ]]

  local cmd
  for cmd in init add update remove list apply validate audit current completion help version; do
    [[ "$output" == *"  $cmd "* ]]
  done
}

@test "version output reports the package version" {
  setup_help

  run show_version
  [ "$status" -eq 0 ]
  [ "$output" = "git-auto-switch version $GAS_VERSION" ]
}

ALL_COMMANDS="init add update remove list apply validate audit current completion version help"

@test "every command's --help and -h print its usage and exit 0 without a config (issue #214)" {
  local cmd flag
  for cmd in $ALL_COMMANDS; do
    for flag in --help -h; do
      run_gas "$cmd" "$flag"
      [ "$status" -eq 0 ]
      [[ "$output" == "USAGE:"$'\n'"  gas $cmd"* ]]
      [[ "$output" == *"gas --no-color $cmd "* ]]
      [ -z "$stderr" ]
    done
  done
  [ ! -e "$CONFIG_FILE" ]
}

@test "every flag a command accepts is in its --help (issue #214)" {
  local cmd flag supported
  for cmd in $ALL_COMMANDS; do
    run_gas "$cmd" --bogus
    [ "$status" -eq 2 ]
    [[ "$stderr" == *"(supported: "*")"* ]]
    supported="${stderr#*(supported: }"
    supported="${supported%%)*}"
    run_gas "$cmd" --help
    for flag in ${supported//,/ }; do
      [[ "$output" == *"$flag  "* || "$output" == *"$flag <"* ]]
    done
  done
}

@test "help wraps to COLUMNS and never breaks a long word (issue #214)" {
  local width topic longest
  for width in 20 100; do
    for topic in "" $ALL_COMMANDS; do
      COLUMNS="$width" run_gas help "$topic"
      [ "$status" -eq 0 ]
      # A longer line is allowed only for one unbreakable word.
      run awk -v w="$width" 'length($0) > w && NF > 1' <<< "$output"
      [ -z "$output" ]
    done
  done

  # The width is used, not only respected.
  COLUMNS=100 run_gas help
  longest="$(awk '{ if (length($0) > m) m = length($0) } END { print m }' <<< "$output")"
  [ "$longest" -gt 80 ]
}

@test "help is styled under FORCE_COLOR and carries the same text as plain help (issue #214)" {
  local esc=$'\033' plain topic
  for topic in "" apply; do
    NO_COLOR=1 FORCE_COLOR=1 COLUMNS=40 run_gas help "$topic"
    plain="$output"
    [[ "$plain" != *"$esc"* ]]

    FORCE_COLOR=1 COLUMNS=40 run_gas help "$topic"
    [[ "$output" == *"$esc[1mUSAGE:$esc[0m"* ]]
    [[ "$output" == *"$esc[34mgas $topic"* ]]
    [ "$(sed "s/$esc\[[0-9;]*m//g" <<< "$output")" = "$plain" ]
  done
}

@test "help prints a config path with blanks and non-ASCII characters whole" {
  HOME="$TEST_TEMP_DIR/my  hôme" COLUMNS=20 LC_ALL=C.UTF-8 run_gas help
  [ "$status" -eq 0 ]
  [[ "$output" == *"  $TEST_TEMP_DIR/my  hôme/.git-auto-switch/config.json"* ]]
}
