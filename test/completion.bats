#!/usr/bin/env bats

load test_helper

SHELLS="bash zsh fish"

# write_config <jq filter> - config.json holding the accounts the filter makes.
write_config() {
  jq -n "{version: \"1.0.0\", accounts: ($1)}" > "$CONFIG_FILE"
}

# complete_bash <word>... - what bash offers for `<word>...<TAB>`, one
# candidate per line, in $output. stderr is kept apart in $stderr.
complete_bash() {
  cat > "$TEST_TEMP_DIR/complete.bash" <<'EOF'
set -u
source "$PROJECT_ROOT/completions/gas.bash"
COMP_WORDS=("$@")
COMP_CWORD=$(($# - 1))
_gas
if [[ ${#COMPREPLY[@]} -gt 0 ]]; then
  printf '%s\n' "${COMPREPLY[@]}"
fi
EOF
  run --separate-stderr "$BASH" "$TEST_TEMP_DIR/complete.bash" "$@"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

# complete_zsh <rc lines> <line>... - types each line and a TAB in a real zsh
# and sets $output to the resulting command lines, one per line. A completed
# word is followed by a space. `@` stands for "print this line, start again".
complete_zsh() {
  local printed="$TEST_TEMP_DIR/zsh-lines"
  command -v zsh > /dev/null || skip "zsh is not installed"
  mkdir -p "$TEST_TEMP_DIR/zdot"
  {
    printf '%s\n' "PS1=" "$1"
    printf '%s\n' "dump() { print -r -- \"\$BUFFER|\" >> '$printed'; BUFFER=; }"
    printf '%s\n' "zle -N dump" "bindkey '@' dump"
  } > "$TEST_TEMP_DIR/zdot/.zshrc"
  shift
  : > "$printed"
  { printf '%s\t@' "$@"; printf '\nexit\n'; } > "$TEST_TEMP_DIR/zsh-keys"
  # The caller's exported FPATH may hold another _gas.
  run run_pty "$TEST_TEMP_DIR/zsh-keys" env -u FPATH ZDOTDIR="$TEST_TEMP_DIR/zdot" \
    TERM=xterm zsh -d -i
  if [ "$status" -eq 127 ]; then skip "no PTY driver"; fi
  [ "$status" -eq 0 ]
  output="$(< "$printed")"
}

ZSH_EVAL_RC='autoload -Uz compinit; compinit -u -D; eval "$(< $PROJECT_ROOT/completions/gas.zsh)"'

# complete_fish <line> - what fish offers for the line, without descriptions.
complete_fish() {
  command -v fish > /dev/null || skip "fish is not installed"
  run --separate-stderr fish --no-config -c \
    'source $argv[1]; complete -C $argv[2] | string replace -r "\t.*" ""; true' \
    "$PROJECT_ROOT/completions/gas.fish" "$1"
  [ "$status" -eq 0 ]
}

# The commands `gas help` lists, and the long flags each one accepts according
# to its own usage error: what every completion script has to offer.
gas_commands() {
  run_gas help
  commands="$(awk '/^COMMANDS:/ { on = 1; next } /^EXAMPLES:/ { on = 0 }
    on && /^  [a-z]/ { print $1 }' <<< "$output")"
  [ "$(wc -l <<< "$commands")" -ge 11 ]
}
gas_flags() {
  run_gas "$1" --bogus
  flags="${stderr#*(supported: }"
  flags="$(tr -d ' ' <<< "${flags%%)*}" | tr ',' '\n' | sort)"
  [[ "$flags" == --* ]]
}

@test "gas completion <shell> prints the shipped script without a config or jq (issue #222)" {
  local shell
  mkdir "$TEST_TEMP_DIR/bin"
  ln -s "$(command -v cat)" "$(command -v dirname)" "$BASH" "$TEST_TEMP_DIR/bin/"
  for shell in $SHELLS; do
    run --separate-stderr env PATH="$TEST_TEMP_DIR/bin" "$BASH" "$PROJECT_ROOT/git-auto-switch" completion "$shell"
    [ "$status" -eq 0 ]
    [ -z "$stderr" ]
    [ "$output" = "$(< "$PROJECT_ROOT/completions/gas.$shell")" ]
  done
  [ ! -e "$CONFIG_FILE" ]
}

@test "the npm and pip launcher path prints the script when jq and git are missing (issue #222)" {
  local args
  mkdir "$TEST_TEMP_DIR/bin"
  ln -s "$(command -v cat)" "$(command -v dirname)" "$BASH" "$TEST_TEMP_DIR/bin/"
  for args in "completion bash" "--no-color completion bash"; do
    # shellcheck disable=SC2086  # split on purpose
    run --separate-stderr env PATH="$TEST_TEMP_DIR/bin" "$BASH" "$PROJECT_ROOT/lib/bootstrap.sh" \
      --target "$PROJECT_ROOT/git-auto-switch" $args < /dev/null
    [ "$status" -eq 0 ]
    [ -z "$stderr" ]
    [ "$output" = "$(< "$PROJECT_ROOT/completions/gas.bash")" ]
  done
}

@test "gas completion rejects a missing, unknown or extra shell (issue #222)" {
  run_gas completion
  assert_usage_error completion "Missing shell for 'completion' (supported: bash, zsh, fish)"
  run_gas completion ../gas
  assert_usage_error completion "Unknown shell for 'completion': ../gas (supported: bash, zsh, fish)"
  run_gas completion bash zsh
  assert_usage_error completion "Unexpected extra argument for 'completion': zsh"
}

@test "a missing completion script is an error, not empty output (issue #222)" {
  cp -R "$PROJECT_ROOT/git-auto-switch" "$PROJECT_ROOT/lib" "$TEST_TEMP_DIR/"
  run --separate-stderr bash "$TEST_TEMP_DIR/git-auto-switch" completion bash
  [ "$status" -eq 1 ]
  [ -z "$output" ]
  [[ "$stderr" == *"Completion script not found: "*"/completions/gas.bash"* ]]
}

@test "the bash script passes bash -n (issue #222)" {
  run bash -n "$PROJECT_ROOT/completions/gas.bash"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the zsh script passes zsh -n (issue #222)" {
  command -v zsh > /dev/null || skip "zsh is not installed"
  run zsh -n "$PROJECT_ROOT/completions/gas.zsh"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "the fish script passes fish -n (issue #222)" {
  command -v fish > /dev/null || skip "fish is not installed"
  run fish -n "$PROJECT_ROOT/completions/gas.fish"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "bash completes commands, also after --no-color (issue #222)" {
  complete_bash gas ap
  [ "$output" = "apply" ]
  complete_bash gas --no-color ap
  [ "$output" = "apply" ]
  complete_bash gas help ap
  [ "$output" = "apply" ]
  complete_bash gas completion ""
  [ "$output" = $'bash\nzsh\nfish' ]
  complete_bash gas nosuch ""
  [ -z "$output" ]
}

@test "bash registers the completion for gas and git-auto-switch (issue #222)" {
  # shellcheck disable=SC2016  # expanded by the inner bash
  run bash -c 'eval "$(bash "$PROJECT_ROOT/git-auto-switch" completion bash)"; complete -p gas git-auto-switch'
  [ "$status" -eq 0 ]
  [ "$output" = $'complete -F _gas gas\ncomplete -F _gas git-auto-switch' ]
}

@test "bash offers every command and exactly the flags it accepts (issue #222)" {
  local commands flags cmd
  gas_commands
  complete_bash gas ""
  [ "$(sort <<< "$output")" = "$(sort <<< "$commands")" ]
  for cmd in $commands; do
    gas_flags "$cmd"
    complete_bash gas "$cmd" --
    [ "$(sort <<< "$output")" = "$flags" ]
  done
}

@test "bash completes one account id for apply, update and remove (issue #222)" {
  local cmd
  write_config '[{id: "work"}, {id: "personal"}]'
  for cmd in apply update remove; do
    complete_bash gas "$cmd" ""
    [ "$output" = $'work\npersonal' ]
    complete_bash gas "$cmd" wo
    [ "$output" = "work" ]
    complete_bash gas "$cmd" work ""
    [ -z "$output" ]
  done
  complete_bash gas apply --yes wo
  [ "$output" = "work" ]
}

@test "bash completes the values of gas update (issue #224)" {
  write_config '[{id: "work"}]'
  mkdir -p "$TEST_TEMP_DIR/my clients"
  complete_bash gas update --name x ""
  [ "$output" = "work" ]
  complete_bash gas update work --name ""
  [ -z "$output" ]
  complete_bash gas update work --add-workspace "$TEST_TEMP_DIR/my"
  [ "$output" = "$TEST_TEMP_DIR/my clients" ]
  complete_bash gas update work --remove-workspace x --n
  [ "$output" = "--name" ]
}

# Bash 4 and later split an unquoted value at `@`, which is in the default
# COMP_WORDBREAKS: john@x.com arrives as the words john, @ and x.com.
@test "bash offers the account ids after a value it split at @ (issue #268)" {
  write_config '[{id: "work"}, {id: "personal"}]'
  complete_bash gas update --git-email john @ x.com ""
  [ "$output" = $'work\npersonal' ]
  complete_bash gas update --git-email john @ x.com wo
  [ "$output" = "work" ]
  complete_bash gas update --add-workspace /src/a @ b --git-email john @ x.com ""
  [ "$output" = $'work\npersonal' ]
  complete_bash gas update --git-name @ john ""
  [ "$output" = $'work\npersonal' ]
  complete_bash gas update --git-email john @ x.com work ""
  [ -z "$output" ]
  complete_bash gas update --git-email john @ x.com --na
  [ "$output" = "--name" ]
}

@test "bash offers nothing inside a value it split at @ (issue #268)" {
  write_config '[{id: "work"}]'
  complete_bash gas update --git-email john @
  [ -z "$output" ]
  complete_bash gas update --git-email john @ ""
  [ -z "$output" ]
  complete_bash gas update --git-email john @ wo
  [ -z "$output" ]
}

@test "fish completes the values of gas update (issue #224)" {
  write_config '[{id: "work"}]'
  mkdir -p "$TEST_TEMP_DIR/clients"
  complete_fish "gas update --name x "
  [ "$output" = "work" ]
  complete_fish "gas update work --name "
  [ -z "$output" ]
  complete_fish "gas update work --add-workspace $TEST_TEMP_DIR/cl"
  [ "$output" = "$TEST_TEMP_DIR/clients/" ]
}

@test "zsh completes the values of gas update (issue #224)" {
  write_config '[{id: "work"}]'
  mkdir -p "$TEST_TEMP_DIR/clients"
  complete_zsh "$ZSH_EVAL_RC" "gas update --name x w" "gas update work --name w" \
    "gas update work --add-workspace $TEST_TEMP_DIR/cl"
  [ "$output" = "gas update --name x work |
gas update work --name w|
gas update work --add-workspace $TEST_TEMP_DIR/clients/|" ]
}

# Ids gas itself refuses, because config.json can be edited by hand.
HOSTILE_ACCOUNTS='[{id: "work"}, {id: "$(touch pwned)"}, {id: "`touch pwned`"},
  {id: "w;touch pwned"}, {id: "wor\ntouch pwned"}, {id: "work\n"}, {id: "-rf"},
  {id: "wörk"}, {id: ""}, {id: 7}, {}, null]'

@test "bash neither runs nor offers an id with shell syntax (issue #222)" {
  write_config "$HOSTILE_ACCOUNTS"
  cd "$TEST_TEMP_DIR"
  complete_bash gas apply ""
  [ "$output" = "work" ]
  [ ! -e pwned ]
  cd "$PROJECT_ROOT"
}

@test "bash offers no id, silently, without jq or a valid config (issue #222)" {
  complete_bash gas apply ""
  [ -z "$output" ]
  echo '{broken' > "$CONFIG_FILE"
  complete_bash gas apply ""
  [ -z "$output" ]
  write_config '[{id: "work"}]'
  mkdir "$TEST_TEMP_DIR/empty"
  run --separate-stderr env PATH="$TEST_TEMP_DIR/empty" "$BASH" "$TEST_TEMP_DIR/complete.bash" gas apply ""
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "zsh completes commands, shells and one account id (issue #222)" {
  write_config "$HOSTILE_ACCOUNTS"
  cd "$TEST_TEMP_DIR"
  complete_zsh "$ZSH_EVAL_RC" "gas ap" "git-auto-switch --no-color ap" "gas help ap" \
    "gas completion z" "gas apply " "gas remove w" "gas apply --yes w" "gas apply work w"
  [ "$output" = "gas apply |
git-auto-switch --no-color apply |
gas help apply |
gas completion zsh |
gas apply work |
gas remove work |
gas apply --yes work |
gas apply work w|" ]
  [ ! -e pwned ]
  cd "$PROJECT_ROOT"
}

@test "zsh offers no id, silently, without a config (issue #222)" {
  complete_zsh "$ZSH_EVAL_RC" "gas apply "
  [ "$output" = "gas apply |" ]
}

@test "zsh loads the script as an autoloaded _gas and does nothing without compinit (issue #222)" {
  command -v zsh > /dev/null || skip "zsh is not installed"
  mkdir "$TEST_TEMP_DIR/functions"
  cp "$PROJECT_ROOT/completions/gas.zsh" "$TEST_TEMP_DIR/functions/_gas"
  complete_zsh "fpath=('$TEST_TEMP_DIR/functions' \$fpath); autoload -Uz compinit; compinit -u -D" "gas ap" "gas cur"
  [ "$output" = $'gas apply |\ngas current |' ]

  # shellcheck disable=SC2016  # expanded by zsh
  run zsh -f -c 'eval "$(< $PROJECT_ROOT/completions/gas.zsh)"'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "zsh offers every command and exactly the flags it accepts (issue #222)" {
  local commands flags cmd flag all=() typed=() expected=""
  read -ra all <<< "--add-workspace --check-ssh --dry-run --fix --git-email --git-name --help --json --name --no-passphrase --no-prompt --remove-workspace --yes"
  gas_commands
  for cmd in $commands; do
    typed+=("gas $cmd")
    expected+="gas $cmd |"$'\n'
    gas_flags "$cmd"
    # A flag this list lacks would never be typed below.
    [ -z "$(comm -23 <(echo "$flags") <(printf '%s\n' "${all[@]}" | sort))" ]
    for flag in "${all[@]}"; do
      typed+=("gas $cmd $flag")
      if grep -qx -- "$flag" <<< "$flags"; then flag+=" "; fi
      expected+="gas $cmd $flag|"$'\n'
    done
  done
  complete_zsh "$ZSH_EVAL_RC" "${typed[@]}"
  diff <(printf '%s' "$expected") <(printf '%s\n' "$output")
}

@test "fish completes commands, flags and one account id (issue #222)" {
  local commands flags cmd
  write_config "$HOSTILE_ACCOUNTS"
  cd "$TEST_TEMP_DIR"
  complete_fish "gas ap"
  [ "$output" = "apply" ]
  complete_fish "git-auto-switch --no-color ap"
  [ "$output" = "apply" ]
  complete_fish "gas apply "
  [ "$output" = "work" ]
  complete_fish "gas apply --yes w"
  [ "$output" = "work" ]
  complete_fish "gas apply work "
  [ -z "$output" ]
  [ ! -e pwned ]
  cd "$PROJECT_ROOT"

  gas_commands
  complete_fish "gas "
  [ "$(sort <<< "$output")" = "$(sort <<< "$commands")" ]
  for cmd in $commands; do
    gas_flags "$cmd"
    complete_fish "gas $cmd --"
    [ "$(sort <<< "$output")" = "$flags" ]
  done

  rm "$CONFIG_FILE"
  complete_fish "gas apply "
  [ -z "$output" ]
  [ -z "$stderr" ]
}

@test "the npm package holds the completion scripts (issue #222)" {
  command -v npm > /dev/null || skip "npm is not installed"
  local shell
  (cd "$PROJECT_ROOT" && npm pack --silent --pack-destination "$TEST_TEMP_DIR") > /dev/null
  run tar -tzf "$TEST_TEMP_DIR"/git-auto-switch-*.tgz
  [ "$status" -eq 0 ]
  for shell in $SHELLS; do
    grep -qx "package/completions/gas.$shell" <<< "$output"
  done
}

# CI has no setuptools, so a stub stands in for it; the build step is ours.
@test "the Python build copies the completion scripts beside the CLI (issue #222)" {
  command -v python3 > /dev/null || skip "python3 is not installed"
  local shell
  mkdir -p "$TEST_TEMP_DIR/stub/setuptools/command"
  echo 'def setup(cmdclass): cmdclass["build_py"]().run()' > "$TEST_TEMP_DIR/stub/setuptools/__init__.py"
  : > "$TEST_TEMP_DIR/stub/setuptools/command/__init__.py"
  cat > "$TEST_TEMP_DIR/stub/setuptools/command/build_py.py" <<'EOF'
import os
class build_py:
    build_lib = os.environ["BUILD_LIB"]
    def run(self):
        pass
EOF
  PYTHONPATH="$TEST_TEMP_DIR/stub" PYTHONDONTWRITEBYTECODE=1 BUILD_LIB="$TEST_TEMP_DIR/build" \
    python3 "$PROJECT_ROOT/setup.py"
  for shell in $SHELLS; do
    run --separate-stderr bash "$TEST_TEMP_DIR/build/git_auto_switch/scripts/git-auto-switch" completion "$shell"
    [ "$status" -eq 0 ]
    [ "$output" = "$(< "$PROJECT_ROOT/completions/gas.$shell")" ]
  done
  # The wheel is built from the sdist, which holds only what MANIFEST.in names.
  grep -qx 'recursive-include completions gas.\*' "$PROJECT_ROOT/MANIFEST.in"
}
