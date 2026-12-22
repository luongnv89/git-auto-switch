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
unset GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM XDG_CONFIG_HOME GAS_SSH_KNOWN_HOSTS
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
for cmd in init add remove list apply validate audit current version help; do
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
# The audit summary changes with issue #218. CI runs this copy against that
# change too, so both wordings are accepted until it lands.
check "audit reports the mismatch"   1 "Issues found: 1$|1 repo, 2 issues, 0 failed" gas audit < /dev/null
check "audit --fix repairs it"       1 "Fixed (1 issue|2 issues)" gas audit --fix < /dev/null
check "audit is clean afterwards"    0 "Issues found: 0$|1 repo, 0 issues, 0 failed" gas audit < /dev/null
check "hook allows the right email"  0 "right"                 git -C "$repo" commit --allow-empty -m right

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
check "remove <id>"                  0 "removed successfully"  gas remove work <<< $'y\ny'
check "remove prompts without an id" 0 "removed successfully"  gas remove <<< $'1\ny\nn'
check "removed account is gone"      1 "No accounts configured" gas remove work < /dev/null

echo
echo "e2e: $passed passed, $failed failed"
[[ "$failed" -eq 0 ]]
