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

# Get current repository path
repo_path=$(git rev-parse --show-toplevel 2>/dev/null || echo "")
if [[ -z "$repo_path" ]]; then
  exit 0
fi

# Find matching account by workspace. The workspace transform below mirrors
# expand_path() in lib/core/utils.sh — the standalone hook cannot call it, so
# keep the two in sync: leading ~ -> $HOME, trailing slashes stripped.
expected_email=$(jq -r --arg repo "$repo_path" '
  .accounts[] |
  select(.workspaces[] as $ws | ($repo + "/") | startswith(
    (($ws | sub("^~"; env.HOME) | sub("/+$"; "")) | if . == "" then "/" else . end) + "/")) |
  .git_email
' "$CONFIG_FILE" | head -n1)

# If no matching workspace, allow commit (not managed)
if [[ -z "$expected_email" ]]; then
  exit 0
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

exit 0
HOOK
}

# Generate a hook wrapper that chains to the repo's own .git/hooks/<hook_type>
# after running the gas check. Issue #73: when core.hooksPath points at
# $HOOKS_DIR, Git skips .git/hooks entirely — this wrapper restores them.
# Usage: generate_chained_hook <hook_type>  e.g. pre-commit, pre-push, commit-msg
generate_chained_hook() {
  local hook_type="$1"
  cat <<HOOK
#!/usr/bin/env bash
# Chained $hook_type hook for git-auto-switch (issue #73).
# Runs the gas-managed $hook_type first, then delegates to the repo's own
# .git/hooks/$hook_type if it exists and is executable.

set -euo pipefail

GAS_HOOKS_DIR="\${GAS_HOOKS_DIR:-\$HOME/.git-hooks}"
REPO_HOOK="\$(git rev-parse --git-path hooks)/$hook_type"

# Run the gas-managed hook if present
if [[ -x "\$GAS_HOOKS_DIR/$hook_type" ]]; then
  "\$GAS_HOOKS_DIR/$hook_type" "\$@" || exit \$?
fi

# Chain to the repository's own hook (issue #73)
if [[ -x "\$REPO_HOOK" && "\$REPO_HOOK" != "\$GAS_HOOKS_DIR/$hook_type" ]]; then
  exec "\$REPO_HOOK" "\$@"
fi

exit 0
HOOK
}
