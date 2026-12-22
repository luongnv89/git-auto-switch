#!/usr/bin/env bash
# Apply SSH configuration: the managed-block rewrite, config backup and
# connection validation.
#
# Host-key trust and key generation live in sibling modules sourced below
# (issue #175, F-CLEAN-004), so every consumer keeps one path in:
#   lib/applicators/ssh_known_hosts.sh   GitHub fingerprints + known_hosts verification
#   lib/applicators/ssh_keygen.sh        the ensure_ssh_key generation flow

_SSH_LIB_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/applicators/ssh_known_hosts.sh
source "$_SSH_LIB_DIR/ssh_known_hosts.sh"
# shellcheck source=lib/applicators/ssh_keygen.sh
source "$_SSH_LIB_DIR/ssh_keygen.sh"
unset _SSH_LIB_DIR

# Backup SSH config
backup_ssh_config() {
  create_backup "$SSH_CONFIG" "ssh_config"
}

# Extract the Host aliases declared inside the existing managed SSH block.
# Emits one alias per line. Used by issue #70 to detect entries that are
# about to be removed because they are no longer in config.json.
extract_managed_ssh_aliases() {
  local config_file="${1:-$SSH_CONFIG}"
  [[ -f "$config_file" ]] || return 0
  # Print lines between markers, then extract "Host <alias>" entries.
  # sed -E (ERE +) is portable across GNU sed and BSD sed (macOS);
  # the BRE backslash-plus form is GNU-only and matches a literal "+" on BSD (issue #91).
  sed -n "/$MARKER_START/,/$MARKER_END/p" "$config_file" 2>/dev/null \
    | sed -nE 's/^[[:space:]]*Host[[:space:]]+([^[:space:]]+)$/\1/p'
}

# The aliases of the existing managed SSH block whose HostName is github.com,
# one per line. The first HostName of an alias counts, as it does for ssh.
extract_managed_github_aliases() {
  sed -n "/$MARKER_START/,/$MARKER_END/p" "$SSH_CONFIG" 2>/dev/null | awk '
    tolower($1) == "host" { alias = (NF == 2 ? $2 : ""); next }
    tolower($1) == "hostname" && alias != "" && !seen[alias]++ {
      if (tolower($2) == "github.com") print alias
    }
  '
}

# Issue #70/#106: the shared precheck behind every SSH managed-block rewrite.
# Warns about aliases in the existing managed block that are not in
# config.json, asks before removing them in interactive mode, and records
# them in GAS_REMOVED_SSH_ALIASES for the apply summary, and the GitHub ones
# in GAS_REMOVED_GITHUB_ALIASES for the remote rewrite. Returns 0 when the
# rewrite may proceed, 1 when the user chose to keep the existing block.
# Reads GAS_NO_PROMPT (issue #110) instead of a "true"/"false" string param.
gas_ssh_managed_block_precheck() {
  local no_prompt="${GAS_NO_PROMPT:-false}"

  # Issue #70: the removed-alias collector must exist even on the
  # 'gas apply <id|alias>' path, where cmd_apply returns before its own init.
  # The :- form is the repo's set -u guard and is safe on Bash 3.2, where
  # += on an unset variable is an unbound-variable error.
  GAS_REMOVED_SSH_ALIASES="${GAS_REMOVED_SSH_ALIASES:-}"
  GAS_REMOVED_GITHUB_ALIASES="${GAS_REMOVED_GITHUB_ALIASES:-}"

  if [[ ! -f "$SSH_CONFIG" ]]; then
    return 0
  fi

  if ! grep -q "$MARKER_START" "$SSH_CONFIG"; then
    return 0
  fi

  # Issue #70: detect aliases in the existing block that are not in config.json
  local existing_aliases current_aliases unknown_aliases=""
  existing_aliases=$(extract_managed_ssh_aliases "$SSH_CONFIG")
  if [[ -n "$existing_aliases" && -n "${STATE_JSON:-}" ]]; then
    current_aliases=$(echo "$STATE_JSON" | jq -r '.accounts[].ssh_alias' 2>/dev/null || true)
    while IFS= read -r alias; do
      [[ -z "$alias" ]] && continue
      if ! echo "$current_aliases" | grep -qx "$alias"; then
        unknown_aliases+="$alias"$'\n'
      fi
    done <<< "$existing_aliases"
  fi

  if [[ -n "$unknown_aliases" ]]; then
    # Read the HostNames now: the rewrite removes them from the file, and a
    # remote on a non-GitHub host must stay as it is (issue #71 criterion 4).
    GAS_REMOVED_GITHUB_ALIASES+="$(extract_managed_github_aliases)"$'\n'
    log_warn "The existing managed SSH config block contains aliases not in config.json:"
    echo "$unknown_aliases" | while IFS= read -r a; do
      if [[ -n "$a" ]]; then echo "  - $a"; fi
    done
    if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
      log_info "[dry-run] Would remove these aliases from the managed block (asks first on a terminal without --yes)"
      GAS_REMOVED_SSH_ALIASES+="$unknown_aliases"
      return 0
    fi
    if [[ "$no_prompt" != "true" && -t 0 ]]; then
      local confirm=""
      read -rp "Remove these aliases from the managed SSH block? [y/N] " confirm
      if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
        return 1
      fi
    else
      log_warn "Non-interactive mode: removing unknown aliases without confirmation:"
      echo "$unknown_aliases" | while IFS= read -r a; do
        if [[ -n "$a" ]]; then echo "  - $a"; fi
      done
    fi
    # Issue #70 criterion 4: record what was removed so the final apply
    # summary can list every removed alias.
    GAS_REMOVED_SSH_ALIASES+="$unknown_aliases"
  fi
  return 0
}

# Remove managed SSH config block.
# Non-interactive behavior comes from GAS_NO_PROMPT (issue #110), read by the
# precheck directly.
remove_managed_ssh_config() {
  if ! gas_ssh_managed_block_precheck; then
    log_info "Keeping existing managed SSH block (aliases preserved)."
    return 0
  fi

  if [[ ! -f "$SSH_CONFIG" ]]; then
    return 0
  fi

  if grep -q "$MARKER_START" "$SSH_CONFIG"; then
    # Pre-remove backup via create_backup (issue #105): owner-only 0600 under
    # BACKUP_DIR and rotated by prune_backups, not a raw world-readable .bak.
    create_backup "$SSH_CONFIG" "ssh_config"

    # Issue #106 (F-BUG-010): one atomic compose -> same-dir temp -> chmod 600
    # -> rename over the resolved target; a failure leaves the previous block
    # intact and writes through symlinks instead of replacing them.
    if ! atomic_write_managed_block "$SSH_CONFIG" ""; then
      log_error "Could not rewrite $SSH_CONFIG; the previous content is intact."
      return 1
    fi

    log_info "Removed existing managed SSH config block"
  fi
}

# _preview_ssh_config — apply_ssh_config under GAS_DRY_RUN: the same generator
# and precheck, no write (issue #227).
_preview_ssh_config() {
  local ssh_block
  ssh_block=$(generate_ssh_config) || return 1
  gas_ssh_managed_block_precheck
  preview_managed_block "$SSH_CONFIG" "$ssh_block"
}

# Apply SSH config for all accounts
# Non-interactive behavior comes from GAS_NO_PROMPT (issue #110), read by the
# precheck directly.
apply_ssh_config() {
  require_jq

  if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
    _preview_ssh_config
    return $?
  fi

  # Ensure .ssh directory exists with the permissions sshd/ssh expect
  mkdir -p "$HOME/.ssh"
  chmod 700 "$HOME/.ssh"
  touch "$SSH_CONFIG"
  chmod 600 "$SSH_CONFIG"

  # Backup existing config
  backup_ssh_config

  # Issue #106: generate the replacement BEFORE any mutation, so a generator
  # failure leaves the existing file untouched. The || guard matters outside
  # the entry script's set -e (bats): a failed substitution must not continue
  # with an empty block, which would remove the old block and install nothing.
  local ssh_block
  ssh_block=$(generate_ssh_config) || return 1

  # Issue #70: warns about unknown aliases; a decline keeps the old block.
  if ! gas_ssh_managed_block_precheck; then
    # Issue #166: record the keep so the apply summary reports this block as
    # kept, not updated; the skip itself stays a success (exit 0).
    GAS_SSH_BLOCK_KEPT=true
    log_info "Keeping existing managed SSH block (aliases preserved)."
    return 0
  fi

  if grep -q "$MARKER_START" "$SSH_CONFIG"; then
    create_backup "$SSH_CONFIG" "ssh_config"
  fi

  # Issue #106: one atomic rewrite — old block out, new block in, a single
  # rename — instead of an in-place sed removal followed by a separate append.
  if ! atomic_write_managed_block "$SSH_CONFIG" "$ssh_block"; then
    log_error "Could not rewrite $SSH_CONFIG; the previous content is intact."
    return 1
  fi

  log_success "SSH config updated"
}

# Validate SSH connection for an account
validate_ssh_connection() {
  local account_json="$1"

  local ssh_alias name ssh_key_path
  ssh_alias=$(echo "$account_json" | jq -r '.ssh_alias')
  name=$(echo "$account_json" | jq -r '.name')
  ssh_key_path=$(echo "$account_json" | jq -r '.ssh_key_path // empty')

  log_info "Testing SSH connection for $name..."

  local expanded_key
  expanded_key=$(expand_path "$ssh_key_path")

  # Test SSH connection with the account's specific key, bypassing any
  # Host github.com entry in ~/.ssh/config that could authenticate with a
  # different key (issue #69). Uses the alias's HostName via -F /dev/null
  # plus explicit -i and IdentitiesOnly.
  local output gh_login=""
  if [[ -f "$expanded_key" ]]; then
    if output=$(ssh -F /dev/null -i "$expanded_key" -o IdentitiesOnly=yes -o IdentityAgent=none -o StrictHostKeyChecking=yes -o ConnectTimeout=10 -T git@github.com 2>&1); then
      gh_login=$(echo "$output" | sed -n 's/.*Hi \([a-zA-Z0-9_-]*\)!.*/\1/p' | head -n1)
      log_success "SSH connection successful for $name${gh_login:+ (GitHub user: $gh_login)}"
      return 0
    elif echo "$output" | grep -q "successfully authenticated"; then
      gh_login=$(echo "$output" | sed -n 's/.*Hi \([a-zA-Z0-9_-]*\)!.*/\1/p' | head -n1)
      log_success "SSH connection successful for $name${gh_login:+ (GitHub user: $gh_login)}"
      return 0
    else
      log_error "SSH connection failed for $name: $output"
      return 1
    fi
  else
    # No key path, or no key yet — fall back to alias-based check. The login
    # shows which account ssh's own choice of key belongs to (issue #245).
    if output=$(ssh -T "git@$ssh_alias" 2>&1); then
      gh_login=$(echo "$output" | sed -n 's/.*Hi \([a-zA-Z0-9_-]*\)!.*/\1/p' | head -n1)
      log_success "SSH connection successful for $name${gh_login:+ (GitHub user: $gh_login)}"
      return 0
    elif echo "$output" | grep -q "successfully authenticated"; then
      gh_login=$(echo "$output" | sed -n 's/.*Hi \([a-zA-Z0-9_-]*\)!.*/\1/p' | head -n1)
      log_success "SSH connection successful for $name${gh_login:+ (GitHub user: $gh_login)}"
      return 0
    else
      log_error "SSH connection failed for $name: $output"
      return 1
    fi
  fi
}
