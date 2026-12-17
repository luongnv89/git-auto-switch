#!/usr/bin/env bash
# Common utilities

# Canonicalize a path: expand a leading ~ to $HOME and strip trailing slashes.
# This is the single canonicalizer every workspace/path comparison routes
# through (state lookup, apply/audit/validate, gas current). The generated
# pre-commit hook cannot call it, so it embeds a mirror — keep the two in
# sync (see lib/generators/hooks.sh).
expand_path() {
  local path="$1"
  path="${path/#\~/$HOME}"
  # Drop trailing slashes so "~/ws" and "~/ws/" compare equal; keep "/" itself.
  while [[ "$path" == */ && "$path" != "/" ]]; do
    path="${path%/}"
  done
  echo "$path"
}

# Resolve a path to its physical form (symlinks resolved via cd + pwd -P)
# when it exists on disk, otherwise return it unchanged. Path comparisons that
# mix a logical prefix with a physical one must canonicalize BOTH sides
# through this helper: on macOS $HOME is /var/folders/... while git resolves
# the same directory to /private/var/folders/... (issue #93). The generated
# pre-commit hook cannot call this either, so it embeds a mirror — keep the
# two in sync (see lib/generators/hooks.sh). Bash 3.2-safe: no declare -A,
# no mapfile.
physical_path() {
  local path="$1" resolved
  if resolved=$(cd "$path" 2>/dev/null && pwd -P); then
    printf '%s\n' "$resolved"
  else
    printf '%s\n' "$path"
  fi
}

# Validate email format (basic check)
validate_email() {
  local email="$1"
  [[ "$email" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]
}

# Validate SSH alias (alphanumeric, dash, underscore)
validate_ssh_alias() {
  local alias="$1"
  [[ "$alias" =~ ^[a-zA-Z][a-zA-Z0-9_-]*$ ]]
}

# Validate account name/label (alphanumeric, dash, underscore)
validate_account_name() {
  local name="$1"
  [[ "$name" =~ ^[a-zA-Z][a-zA-Z0-9_-]*$ ]]
}

# Check if jq is available
require_jq() {
  if ! command -v jq &>/dev/null; then
    die "jq is required but not installed. Install with: brew install jq (macOS) or apt install jq (Linux)"
  fi
}

# Generate a safe ID from label
generate_id() {
  local label="$1"
  echo "$label" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | tr -cd 'a-z0-9-'
}

# Create backup with timestamp
create_backup() {
  local source="$1"
  local backup_name="$2"
  local timestamp
  timestamp=$(date +%Y%m%d_%H%M%S)
  local backup_path="$BACKUP_DIR/$timestamp"

  mkdir -p "$backup_path"
  # Backups hold identity config (gitconfig, ssh config) — owner-only.
  chmod 700 "$CONFIG_DIR" "$BACKUP_DIR" "$backup_path"

  if [[ -f "$source" ]]; then
    cp "$source" "$backup_path/$backup_name"
    chmod 600 "$backup_path/$backup_name"
    log_info "Backed up $source to $backup_path/$backup_name"
  fi
}
