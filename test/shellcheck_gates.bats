#!/usr/bin/env bats
# shellcheck_gates.bats - `make lint` and the pre-commit ShellCheck hooks cover
# every shipped shell script, the Bash completion script included (issue #257).

load test_helper

# shellcheck_hooks - one line per pre-commit hook with the id shellcheck: its
# `files` pattern without the quotes, a tab, and its `args`.
shellcheck_hooks() {
  awk '
    function flush() { if (files != "") print files "\t" args; files = args = "" }
    $1 == "-" { flush(); in_hook = ($2 == "id:" && $3 == "shellcheck") }
    in_hook && $1 == "files:" { files = $2; gsub(/^\047|\047$/, "", files) }
    in_hook && $1 == "args:" { args = $0 }
    END { flush() }
  ' "$PROJECT_ROOT/.pre-commit-config.yaml"
}

@test "make lint fails when the Bash completion script has a ShellCheck finding" {
  command -v make > /dev/null || skip "make is not installed"
  command -v shellcheck > /dev/null || skip "shellcheck is not installed"
  local copy="$TEST_TEMP_DIR/repo" script
  mkdir "$copy"
  cp -R "$PROJECT_ROOT"/{Makefile,.shellcheckrc,git-auto-switch,install-curl.sh,completions,lib,scripts} "$copy/"
  # Linting the other scripts takes about 20 s: empty them.
  find "$copy/git-auto-switch" "$copy/install-curl.sh" "$copy/lib" "$copy/scripts" -type f \
    | while IFS= read -r script; do : > "$script"; done
  printf '%s\n' '_gas_finding() {' '  echo $1' '}' >> "$copy/completions/gas.bash"

  run make -C "$copy" lint

  [ "$status" -ne 0 ]
  [[ "$output" == *"In completions/gas.bash line"* ]]
  [[ "$output" == *"SC2086"* ]]
}

@test "the pre-commit ShellCheck hooks check the same files as make lint" {
  command -v make > /dev/null || skip "make is not installed"
  local linted hooked
  linted="$(cd "$PROJECT_ROOT" && printf '%s\n' 'include Makefile' \
    'print-scripts: ; @printf "%s\n" $(SCRIPTS)' \
    | make -s --no-print-directory -f - print-scripts | sort)"
  hooked="$(git -C "$PROJECT_ROOT" ls-files \
    | grep -E -f <(shellcheck_hooks | cut -f 1) | sort)"

  [[ $'\n'"$hooked"$'\n' == *$'\n'"completions/gas.bash"$'\n'* ]]
  diff <(printf '%s\n' "$linted") <(printf '%s\n' "$hooked")
}

# make lint fails on every severity, so a filter on this hook would let through
# findings that make lint rejects, such as an unquoted variable (info).
@test "the ShellCheck hook for the Bash completion script has no severity filter" {
  local pattern args matched=0
  while IFS=$'\t' read -r pattern args; do
    if grep -q -E "$pattern" <<< "completions/gas.bash"; then
      matched=$((matched + 1))
      [[ "$args" != *severity* && "$args" != *"-S"* ]]
    fi
  done < <(shellcheck_hooks)
  [ "$matched" -eq 1 ]
}
