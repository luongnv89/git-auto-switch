#!/usr/bin/env bash
# Generate pre-commit hook

# Generate pre-commit hook that validates email based on workspace
generate_pre_commit_hook() {
  cat <<'HOOK'
#!/usr/bin/env bash
# Pre-commit hook for git-auto-switch
# Validates that the configured Git email matches the expected email for this workspace.
# Issue #73: also runs the repository's own .git/hooks/pre-commit (and other
# hooks) so setting a global core.hooksPath does not silently disable them.

set -euo pipefail

CONFIG_FILE="$HOME/.git-auto-switch/config.json"

# Skip if config doesn't exist
if [[ ! -f "$CONFIG_FILE" ]]; then
  exit 0
fi

# Check if jq is available
if ! command -v jq &>/dev/null; then
  echo "WARNING: jq not found, skipping git-auto-switch email validation" >&2
  exit 0
fi

# physical_path: resolve a path to its physical form (symlinks resolved via
# cd + pwd -P) when it exists on disk, otherwise return it unchanged. This
# mirrors physical_path() in lib/core/utils.sh — the standalone hook cannot
# call it, so keep the two in sync. On macOS $HOME is /var/folders/... while
# git rev-parse --show-toplevel reports the physical /private/var/folders/...,
# so BOTH sides of the workspace comparison below must go through it or the
# prefix match silently fails (issue #93). Bash 3.2-safe: no declare -A, no
# mapfile, no lowercase expansion.
physical_path() {
  local p="$1" resolved
  if resolved=$(cd "$p" 2>/dev/null && pwd -P); then
    printf '%s\n' "$resolved"
  else
    printf '%s\n' "$p"
  fi
}

# Get current repository path, resolved to its physical form
repo_path=$(git rev-parse --show-toplevel 2>/dev/null || echo "")
if [[ -z "$repo_path" ]]; then
  exit 0
fi
repo_path=$(physical_path "$repo_path")

# Issue #73: chain to the repository's own hook. A global (or includeIf)
# core.hooksPath makes Git skip .git/hooks entirely, so run the repo's own
# pre-commit explicitly. --git-dir ignores core.hooksPath and always resolves
# to this repository's own hooks directory; the != "$0" guard prevents
# self-recursion if this file is ever copied into .git/hooks itself.
run_repo_hook() {
  local repo_hook
  repo_hook="$(git rev-parse --git-dir)/hooks/pre-commit"
  if [[ -x "$repo_hook" && "$repo_hook" != "$0" ]]; then
    exec "$repo_hook" "$@"
  fi
  exit 0
}

# Find matching account by workspace. The workspace transform below mirrors
# expand_path() in lib/core/utils.sh — the standalone hook cannot call it, so
# keep the two in sync: leading ~ -> $HOME, trailing slashes stripped, empty
# -> "/". Both the repo path (above) and each workspace are then resolved
# through physical_path() so a symlinked path prefix (macOS $HOME=/var/... vs
# git's /private/var/..., issue #93) cannot break the prefix match.
workspace_pairs=$(jq -r '
  .accounts[] | .git_email as $email | .workspaces[]? | "\($email)\t\(.)"
' "$CONFIG_FILE" 2>/dev/null) || workspace_pairs=""
expected_email=""
while IFS=$'\t' read -r account_email workspace; do
  if [[ -z "$workspace" ]]; then
    continue
  fi
  # expand_path() mirror: leading ~ -> $HOME, trailing slashes stripped.
  workspace="${workspace/#\~/$HOME}"
  while [[ "$workspace" == */ && "$workspace" != "/" ]]; do
    workspace="${workspace%/}"
  done
  if [[ -z "$workspace" ]]; then
    workspace="/"
  fi
  workspace=$(physical_path "$workspace")
  if [[ "$repo_path/" == "$workspace/"* ]]; then
    expected_email="$account_email"
    break
  fi
done <<< "$workspace_pairs"

# If no matching workspace, the repo is not managed by gas — but its own
# hook must still run (issue #73, criterion 3: repos outside workspaces
# behave the same before and after apply).
if [[ -z "$expected_email" ]]; then
  run_repo_hook
fi

# Get configured email for this repo
configured_email=$(git config user.email 2>/dev/null || echo "")

if [[ "$configured_email" != "$expected_email" ]]; then
  echo "========================================"
  echo " Git identity mismatch detected!"
  echo "========================================"
  echo
  echo "Repository: $repo_path"
  echo "Expected email: $expected_email"
  echo "Current email:  $configured_email"
  echo
  echo "To fix, run:"
  echo "  git config user.email \"$expected_email\""
  echo
  echo "Or apply the correct configuration:"
  echo "  git-auto-switch apply"
  echo
  exit 1
fi

# Email check passed — run the repository's own pre-commit (issue #73)
run_repo_hook
HOOK
}

# Generate a hook wrapper that chains to the repo's own .git/hooks/<hook_type>
# after running the gas check. Issue #73: when core.hooksPath points at
# $HOOKS_DIR, Git skips .git/hooks entirely — this wrapper restores them.
# The wrapper NEVER executes itself: the gas hook for pre-push/commit-msg is
# this file, so running "$GAS_HOOKS_DIR/$hook_type" would recurse forever.
# It only delegates to the repo's own hook, resolved via --git-dir (which
# ignores core.hooksPath) with a REPO_HOOK != $0 guard.
# Usage: generate_chained_hook <hook_type>  e.g. pre-push, commit-msg
generate_chained_hook() {
  local hook_type="$1"
  cat <<HOOK
#!/usr/bin/env bash
# Chained $hook_type hook for git-auto-switch (issue #73).
# core.hooksPath makes Git skip the repository's own .git/hooks — this
# wrapper runs it explicitly. It never calls itself: the repo hook is
# resolved with --git-dir (ignores core.hooksPath) and guarded against \$0.

set -euo pipefail

REPO_HOOK="\$(git rev-parse --git-dir)/hooks/$hook_type"

# Chain to the repository's own hook (issue #73) — never to this wrapper
if [[ -x "\$REPO_HOOK" && "\$REPO_HOOK" != "\$0" ]]; then
  exec "\$REPO_HOOK" "\$@"
fi

exit 0
HOOK
}
