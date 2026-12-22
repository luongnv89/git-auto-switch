#!/usr/bin/env bash
#
# e2e_test.sh - drive the real CLI through every command, end to end.
#
# Runs the git-auto-switch entry point (not sourced functions) against a
# temporary HOME, so your ~/.ssh, ~/.gitconfig and hooks are never touched.
# ssh-keyscan is stubbed with GitHub's published keys: no network needed.
#
# Usage: scripts/e2e_test.sh
#

set -euo pipefail

# Git exports GIT_DIR and friends to its hooks; drop them so the git calls
# below act on the temporary repositories, never on this one.
# shellcheck disable=SC2046  # one variable name per line, split on purpose
unset $(git rev-parse --local-env-vars)
unset GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM XDG_CONFIG_HOME GAS_SSH_KNOWN_HOSTS NO_COLOR FORCE_COLOR
unset GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$TMP"' EXIT

export HOME="$TMP/home"
export GAS_NO_PASSPHRASE=true
export GAS_SCAN_CACHE_TTL=0   # repositories are created between commands
# The remote access probe (issue #74) needs real ssh; this harness runs
# offline (ssh-keyscan is already stubbed below), so disable the probe.
export GAS_REMOTE_ACCESS_CHECK=false
mkdir -p "$HOME" "$TMP/bin"

# Stub ssh-keyscan with the keys the CLI itself pins.
# shellcheck disable=SC1091
(source "$ROOT/lib/applicators/ssh.sh" && gas_github_known_host_keys) > "$TMP/keys"
printf '#!/usr/bin/env bash\ncat "%s"\n' "$TMP/keys" > "$TMP/bin/ssh-keyscan"
chmod +x "$TMP/bin/ssh-keyscan"
export PATH="$TMP/bin:$PATH"

passed=0
failed=0

# check <description> <expected exit code> <expected output pattern> <cmd...>
# stdin of the caller reaches the command, so prompts can be answered.
check() {
  local desc="$1" want="$2" pattern="$3" out rc=0
  shift 3
  out="$("$@" 2>&1)" || rc=$?
  if [[ "$rc" -eq "$want" ]] && grep -qE -- "$pattern" <<< "$out"; then
    passed=$((passed + 1))
    echo "  ok    $desc"
  else
    failed=$((failed + 1))
    echo "  FAIL  $desc (exit $rc, expected $want; pattern: $pattern)"
    printf '%s\n' "$out"
  fi
}

gas() { "$ROOT/git-auto-switch" "$@"; }
in_dir() { (cd "$1" && shift && "$@"); }

version="$(tr -d '[:space:]' < "$ROOT/VERSION")"

echo "== Entry points"
check "version"                      0 "version $version" gas version < /dev/null
check "--version"                    0 "version $version" gas --version < /dev/null
check "help"                         0 "USAGE"            gas help < /dev/null
check "unknown command"              2 "Unknown command"  gas no-such-command < /dev/null
check "npm launcher"                 0 "version $version" node "$ROOT/bin/git-auto-switch.js" version < /dev/null
check "pip launcher"                 0 "version $version" \
  env PYTHONPATH="$ROOT" PYTHONDONTWRITEBYTECODE=1 python3 -c \
  'import sys; from git_auto_switch.cli import main; sys.argv = ["gas", "version"]; main()' < /dev/null

echo "== Before init"
check "list is refused"              1 "Not initialized"  gas list < /dev/null
for cmd in init add update remove list apply validate audit current completion version help; do
  check "$cmd --help"                0 "^  gas $cmd"      gas "$cmd" --help < /dev/null
done
check "audit rejects an unknown flag" 2 "Unknown option"  gas audit --bogus < /dev/null
check "list rejects an unknown flag" 2 "Unknown option"   gas list --bogus < /dev/null

echo "== init, list, validate"
# name, workspace, no more workspaces, alias, key, git name, email,
# no second account, apply now
check "init applies the first account" 0 "Initialization complete" gas init \
  <<< $'personal\n\n\n\n\nPat Doe\npat@personal.example\nn\ny'
check "list shows it"                0 "pat@personal.example"  gas list < /dev/null
check "ls alias"                     0 "gh-personal"           gas ls < /dev/null
check "validate passes after init"   0 "Validation passed"     gas validate --no-prompt < /dev/null

echo "== Repositories in the workspace"
repo="$HOME/workspace/personal/demo"
mkdir -p "$repo"
git init -q "$repo"
git -C "$repo" remote add origin https://github.com/octo/demo.git
git -C "$repo" config user.email wrong@example.com
check "current names the account"    0 "pat@personal.example"  in_dir "$repo" gas current < /dev/null
check "whoami outside a workspace"   1 "No account configured" in_dir "$TMP" gas whoami < /dev/null
check "hook blocks a wrong email"    1 "identity mismatch"     git -C "$repo" commit --allow-empty -m wrong
check "audit reports the mismatch"   1 "1 repo, 2 issues, 0 failed" gas audit < /dev/null
check "audit --fix repairs it"       1 "Fixed 2 issues"        gas audit --fix < /dev/null
check "audit is clean afterwards"    0 "1 repo, 0 issues, 0 failed" gas audit < /dev/null
check "hook allows the right email"  0 "right"                 git -C "$repo" commit --allow-empty -m right

echo "== Output for scripts"
# json <jq filter> <command...>: prints "json ok" when stdout is exactly one
# JSON document for which the filter holds, else that stdout. Keeps the exit
# code of the command.
json() {
  local filter="$1" out rc=0
  shift
  out="$("$@" 2>/dev/null)" || rc=$?
  if jq -es "length == 1 and (.[0] | $filter)" <<< "$out" > /dev/null 2>&1; then
    echo "json ok"
  else
    printf '%s\n' "$out"
  fi
  return "$rc"
}
# color_of <command...>: prints "colored" when the output has an escape code,
# else "plain".
color_of() {
  local out rc=0
  out="$("$@" 2>&1)" || rc=$?
  if [[ "$out" == *$'\033['* ]]; then echo "colored"; else echo "plain"; fi
  return "$rc"
}
stdout_of() { "$@" 2>/dev/null; }
exe="$ROOT/git-auto-switch"
tab=$'\t'
# The wrong email again; the remote already uses the alias.
git -C "$repo" config user.email wrong@example.com
account_keys='["git_email", "git_name", "id", "name", "ssh_alias", "ssh_key_path", "workspaces"]'
check "list --json"                  0 "^json ok$"             json \
  "keys == [\"accounts\"] and (.accounts | length) == 1 and (.accounts[0] | keys == $account_keys
    and .id == \"personal\" and .git_email == \"pat@personal.example\")" \
  gas list --json < /dev/null
check "current --json names the mismatch" 0 "^json ok$"        json \
  'keys == ["account", "directory", "global", "issues"] and .account.id == "personal"
    and (.account.workspace | endswith("/workspace/personal")) and (.global | keys == ["email", "name"])
    and .issues == [{kind: "email", expected: "pat@personal.example", actual: "wrong@example.com"}]' \
  in_dir "$repo" gas current --json < /dev/null
check "current --json outside a workspace" 1 "^json ok$"       json \
  '.account == null and .issues == []' in_dir "$TMP" gas current --json < /dev/null
check "validate --json"              0 "^json ok$"             json \
  'keys == ["checks", "errors", "warnings"] and .errors == 0 and .warnings == 0
    and (.checks | all(keys == ["check", "detail", "section", "status"]))
    and (.checks | map(.section) | unique) == ["account:personal", "hook", "state"]' \
  gas validate --json < /dev/null
check "list prints a record in a pipe" 0 \
  "^personal${tab}personal${tab}Pat Doe${tab}pat@personal.example${tab}gh-personal${tab}[^${tab}]*/workspace/personal$" \
  stdout_of gas list < /dev/null
check "current prints field lines in a pipe" 0 \
  "^issue${tab}email${tab}pat@personal.example${tab}wrong@example.com$" \
  stdout_of in_dir "$repo" gas current < /dev/null
check "validate prints records in a pipe" 0 "^account:personal${tab}ok${tab}ssh config${tab}Host gh-personal$" \
  stdout_of gas validate < /dev/null
check "audit prints a record in a pipe" 1 \
  "^personal${tab}[^${tab}]*/workspace/personal/demo${tab}warning${tab}email: expected pat@personal.example, actual wrong@example.com$" \
  stdout_of gas audit < /dev/null
check "audit --json reports the mismatch" 1 "^json ok$"        json \
  'keys == ["repos", "summary"] and .summary == {total: 1, issues: 1, failed: 0, fixed: 0}
    and (.repos[0] | keys == ["account", "issues", "path", "status"] and .status == "warning")
    and .repos[0].issues == [{kind: "email", expected: "pat@personal.example",
      actual: "wrong@example.com", fixed: false}]' \
  gas audit --json < /dev/null
check "audit --fix --json repairs it" 1 "^json ok$"            json \
  '.summary.fixed == 1 and .repos[0].status == "fixed" and .repos[0].issues[0].fixed' \
  gas audit --fix --json < /dev/null
check "audit --json is clean afterwards" 0 "^json ok$"         json \
  '.summary.issues == 0 and .repos[0].status == "ok"' gas audit --json < /dev/null
check "a pipe gets no color"         0 "^plain$"               color_of gas list < /dev/null
check "FORCE_COLOR colors a pipe"    0 "^colored$"             color_of env FORCE_COLOR=1 "$exe" list < /dev/null
check "--no-color wins over FORCE_COLOR" 0 "^plain$"           color_of env FORCE_COLOR=1 "$exe" --no-color list < /dev/null
check "NO_COLOR wins over FORCE_COLOR" 0 "^plain$"             color_of env FORCE_COLOR=1 NO_COLOR=1 "$exe" list < /dev/null
check "--json ignores FORCE_COLOR"   0 "^json ok$"             json '.accounts | length == 1' \
  env FORCE_COLOR=1 "$exe" list --json < /dev/null
check "help <command>"               0 "^  gas list \\[--json\\]" gas help list < /dev/null

echo "== add, apply, remove"
mkdir -p "$HOME/workspace/work"
check "add a second account"         0 "added successfully"    gas add \
  <<< $'work\n\n\n\n\nPat Work\npat@work.example\nn'
check "apply --yes is repeatable"    0 "applied successfully"  gas apply --yes < /dev/null
check "validate passes"              0 "Validation passed"     gas validate --no-prompt < /dev/null
check "apply <id> to one repo"       0 "Applied 'work'"        in_dir "$repo" gas apply work < /dev/null
check "origin uses the new alias"    0 "git@gh-work:octo/demo" git -C "$repo" remote get-url origin
check "apply <alias> switches back"  0 "Applied 'personal'"    in_dir "$repo" gas apply gh-personal < /dev/null
check "apply rejects unknown id"     1 "not found"             in_dir "$repo" gas apply nobody < /dev/null
check "update adds a workspace"      0 "updated successfully"  gas update work --add-workspace "$HOME/clients" < /dev/null
check "update removes a workspace"   0 "- $HOME/clients"       gas update work --remove-workspace "$HOME/clients" < /dev/null
check "update renames the account"   0 "has the id 'job'"      gas update work --name job < /dev/null
check "validate passes after update" 0 "Validation passed"     gas validate --no-prompt < /dev/null
check "update refuses the last workspace" 1 "at least one"     gas update job --remove-workspace "$HOME/workspace/work" < /dev/null
check "update back to the old name"  0 "has the id 'work'"     gas update job --name work < /dev/null
check "remove <id>"                  0 "removed successfully"  gas remove work <<< $'y\ny'
check "remove prompts without an id" 0 "removed successfully"  gas remove <<< $'1\ny\nn'
check "removed account is gone"      1 "No accounts configured" gas remove work < /dev/null

echo "== Shell completion"
# complete_line <word...>: what bash offers for the last word once it has
# evaluated the output of `gas completion bash`.
complete_line() {
  eval "$(gas completion bash)"
  # Read by the completion function.
  # shellcheck disable=SC2034
  local COMP_WORDS=("$@") COMP_CWORD=$(($# - 1))
  _gas
  printf '%s\n' "${COMPREPLY[@]:-}"
}
check "completion bash completes a command" 0 "^apply$"        complete_line gas ap < /dev/null
check "completion zsh"               0 "^#compdef gas git-auto-switch$" gas completion zsh < /dev/null
check "completion fish"              0 "^complete -c gas "     gas completion fish < /dev/null
check "completion rejects an unknown shell" 2 "Unknown shell"  gas completion tcsh < /dev/null

echo
echo "e2e: $passed passed, $failed failed"
[[ "$failed" -eq 0 ]]
