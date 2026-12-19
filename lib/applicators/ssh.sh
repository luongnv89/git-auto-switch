#!/usr/bin/env bash
# Apply SSH configuration

# GitHub's published SSH host-key fingerprints.
# Source: https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints
# These constants are the trust anchor for ensure_github_known_hosts — they
# are never fetched over the network, so a MITM cannot feed us its own keys.
GAS_GITHUB_FINGERPRINT_RSA="SHA256:uNiVztksCsDhcc0u9e8BujQXVUpKZIDTMczCvj3tD2s"
GAS_GITHUB_FINGERPRINT_ECDSA="SHA256:p2QAMXNIC1TJYWeIOttrVc98/R1BUFWu3/LiyKgUfQM"
GAS_GITHUB_FINGERPRINT_ED25519="SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU"

# Known-good github.com host-key lines (same docs page as above).
gas_github_known_host_keys() {
  cat <<'EOF'
github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOMqqnkVzrm0SdG6UOoqKLsabgH5C9okWi0dh2l9GKJl
github.com ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg=
github.com ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQCj7ndNxQowgcQnjshcLrqPEiiphnt+VTTvDP6mHBL9j1aNUkY4Ue1gvwnGLVlOhGeYrnZaMgRK6+PKCUXaDbC7qtbW8gIkhL7aGCsOr/C56SJMy/BCZfxd1nWzAOxSDPgVsmerOBYfNqltV9/hWCqBywINIR+5dIg6JTJ72pcEpEjcYgXkE2YEFXV1JHnsKgbLWNlhScqb2UmyRkQyytRLtL+38TGxkxCflmO+5Z8CSSNY7GidjMIZ7Q4zMjA2n1nGrlTDkzwDCsw+wqFPGQA179cnfGWOWRVruj16z6XyvxvjJwbz0wQZ75XK5tKSb7FNyeIEs4TT4jk+S4dhPeAUC5y+bDYirYgM4GC7uEnztnZyaVWQ7B381AK4Qdrwt51ZqExKbQpTUNn+EjqoTwvqNj4kqx5QUCI0ThS/YkOxJCXmPUWZbhjpCg56i+2aB6CmK2JGhn57K5mj0MNdBXA4/WnwH6XoPWJzK5Nyu2zB3nAZp+S5hpQs+p1vN1/wsjk=
EOF
}

# Verify github.com host keys against the published fingerprints above and
# record the verified keys in known_hosts. Aborts (non-zero) on mismatch.
# Never prompts — safe to call headless in CI. Honors GAS_SSH_KNOWN_HOSTS
# to override the known_hosts path (test hook).
ensure_github_known_hosts() {
  local known_hosts_file="${GAS_SSH_KNOWN_HOSTS:-$HOME/.ssh/known_hosts}"

  # Issue #127 (F-PERF-006): return early when any published key line is
  # already pinned verbatim, including after a partial verified scan. A
  # hostname-only match without a published key still needs verification.
  local allowed pin_entry any_pinned
  allowed=$(gas_github_known_host_keys)
  any_pinned=false
  while IFS= read -r pin_entry; do
    [[ -z "$pin_entry" ]] && continue
    if grep -qFx "$pin_entry" "$known_hosts_file" 2>/dev/null; then
      any_pinned=true
      break
    fi
  done <<< "$allowed"
  if [[ "$any_pinned" == true ]]; then
    return 0
  fi

  local scan_output
  if ! scan_output=$(ssh-keyscan -t rsa,ecdsa,ed25519 github.com 2>/dev/null); then
    log_error "Could not retrieve github.com host keys (ssh-keyscan failed). Refusing to trust host keys blindly — aborting."
    return 1
  fi
  if [[ -z "$scan_output" ]]; then
    log_error "Empty ssh-keyscan result for github.com. Refusing to trust host keys blindly — aborting."
    return 1
  fi

  # Issue #127 (F-PERF-006): one awk pass over the scan output instead of two
  # awk + one grep fork per scanned line. The allowed keyblobs load once in
  # BEGIN and arrive as data (ENVIRON), never interpolated into the program
  # text. ENVIRON also preserves newlines on BSD awk, unlike a -v assignment.
  # Emits the same "github.com <keytype> <keyblob>" lines the old loop built.
  # ssh-keyscan format: <host> <keytype> <base64> [comment]
  local verified
  verified=$(GAS_GITHUB_ALLOWED_KEYS="$allowed" awk '
    BEGIN {
      n = split(ENVIRON["GAS_GITHUB_ALLOWED_KEYS"], rows, "\n")
      for (i = 1; i <= n; i++) {
        if (split(rows[i], f, " ") >= 3) good[f[3]] = 1
      }
    }
    /^[[:space:]]*#/ { next }   # comment line
    NF < 3 { next }             # blank or malformed line
    ($3 in good) { print "github.com " $2 " " $3 }
  ' <<< "$scan_output")

  if [[ -z "$verified" ]]; then
    log_error "github.com host key fingerprint mismatch! None of the scanned keys match GitHub's published fingerprints."
    log_error "Expected (https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints):"
    log_error "  RSA:     $GAS_GITHUB_FINGERPRINT_RSA"
    log_error "  ECDSA:   $GAS_GITHUB_FINGERPRINT_ECDSA"
    log_error "  Ed25519: $GAS_GITHUB_FINGERPRINT_ED25519"
    log_error "Aborting — refusing to trust unverified host keys."
    return 1
  fi

  mkdir -p "$(dirname "$known_hosts_file")"
  touch "$known_hosts_file"
  chmod 600 "$known_hosts_file"

  local entry
  while IFS= read -r entry; do
    [[ -z "$entry" ]] && continue
    if ! grep -qF "$entry" "$known_hosts_file" 2>/dev/null; then
      echo "$entry" >> "$known_hosts_file"
    fi
  done <<< "$verified"

  log_success "Verified github.com host keys against published fingerprints"
}

# Ensure SSH key exists, generate if missing
# Usage: ensure_ssh_key <account_json>
# Reads the named flag globals declared in lib/core/constants.sh (issue #110,
# F-CLEAN-003) instead of positional string params: GAS_NO_PASSPHRASE (also an
# environment/test hook) and GAS_NO_PROMPT, both set once in cmd_apply.
# Honors GAS_SSH_PASSPHRASE (non-interactive/test hook).
# Default posture: prompt for a passphrase; an empty passphrase is rejected
# unless the caller explicitly opts out with --no-passphrase (logged).
# Every prompt is also skipped automatically whenever stdin is not a TTY.
ensure_ssh_key() {
  local account_json="$1"

  local ssh_key_path git_email name acct_id
  ssh_key_path=$(echo "$account_json" | jq -r '.ssh_key_path')
  git_email=$(echo "$account_json" | jq -r '.git_email')
  name=$(echo "$account_json" | jq -r '.name')
  acct_id=$(echo "$account_json" | jq -r '.id')

  local expanded_path
  expanded_path=$(expand_path "$ssh_key_path")

  if [[ -f "$expanded_path" ]]; then
    log_info "SSH key exists: $expanded_path"
    return 0
  fi

  # Issue #72: a missing key for an existing account is suspicious — the
  # saved path may be wrong (typo). Detect when the expanded path contains
  # $HOME beyond its leading position (e.g. /home/me/Users/me/.ssh/...)
  # which means the saved path had a doubled home prefix.
  local home_rest="${expanded_path#"$HOME"}"
  if [[ "$home_rest" == *"$HOME"* ]]; then
    log_error "SSH key path for account '$acct_id' looks wrong: $expanded_path"
    log_error "  The expanded path contains $HOME twice — the saved path is likely a typo."
    log_error "  Saved path: $ssh_key_path"
  fi

  local no_passphrase="${GAS_NO_PASSPHRASE:-false}"
  local no_prompt="${GAS_NO_PROMPT:-false}"

  local passphrase=""
  if [[ "$no_passphrase" == "true" ]]; then
    log_warn "Creating UNENCRYPTED SSH key for account '$acct_id' ($name) (explicit --no-passphrase opt-out)."
  else
    if [[ -n "${GAS_SSH_PASSPHRASE:-}" ]]; then
      passphrase="$GAS_SSH_PASSPHRASE"
    elif [[ -t 0 ]] && [[ "$no_prompt" != "true" ]]; then
      # Issue #72: name the account in the passphrase prompt so the user
      # knows which account the key is being generated for.
      read -r -s -p "Enter passphrase for new SSH key for account '$acct_id' [$expanded_path] (empty requires --no-passphrase): " passphrase
      echo
      if [[ -z "$passphrase" ]]; then
        log_error "Empty passphrase requires explicit --no-passphrase to create an unencrypted key. Aborting."
        return 1
      fi
      local confirm=""
      read -r -s -p "Confirm passphrase: " confirm
      echo
      if [[ "$passphrase" != "$confirm" ]]; then
        log_error "Passphrases do not match. Aborting."
        return 1
      fi
    else
      # Issue #72: non-interactive runs must not silently generate a key
      # for an existing account whose saved key path is missing.
      log_error "SSH key for account '$acct_id' ($name) not found at: $expanded_path"
      log_error "Cannot prompt for a passphrase (non-interactive). Fix the key path in config or set GAS_SSH_PASSPHRASE / use --no-passphrase explicitly. Aborting."
      return 1
    fi
    if [[ -z "$passphrase" ]]; then
      log_error "Empty passphrase requires explicit --no-passphrase to create an unencrypted key. Aborting."
      return 1
    fi
  fi

  # Issue #72: interactive confirmation before generating a key for an
  # existing account whose key is missing.
  if [[ "$no_prompt" != "true" && -t 0 && "$no_passphrase" != "true" ]]; then
    local gen_confirm=""
    read -rp "Generate a new SSH key for account '$acct_id' at $expanded_path? [y/N] " gen_confirm
    if [[ "$gen_confirm" != "y" && "$gen_confirm" != "Y" ]]; then
      log_error "Aborted: no key generated for account '$acct_id'. Fix the key path and re-run."
      return 1
    fi
  fi

  log_info "Generating SSH key for account '$acct_id' ($name)..."
  mkdir -p "$(dirname "$expanded_path")"
  if [[ "$no_passphrase" == "true" ]]; then
    ssh-keygen -t ed25519 -f "$expanded_path" -C "$git_email" -N ""
    log_warn "Generated unencrypted SSH key: $expanded_path (explicit opt-out recorded)"
  else
    # Issue #104 (F-BUG-008): never pass the passphrase via -N — it sits in
    # ssh-keygen's argv, world-readable through ps(1) and /proc/<pid>/cmdline
    # for the lifetime of the process. Feed it through OpenSSH's SSH_ASKPASS
    # mechanism instead: a 0700 helper that holds no secret itself (it reads
    # the passphrase from the environment) is named by SSH_ASKPASS, and
    # ssh-keygen runs without -N. SSH_ASKPASS_REQUIRE=force makes ssh-keygen
    # use the helper even on a TTY (OpenSSH >= 8.4); DISPLAY is the fallback
    # askpass trigger for older clients. The exports are scoped to a subshell
    # so they never leak into later ssh(1) calls, and the helper — which
    # contains no secret — is removed immediately after.
    local askpass_helper keygen_rc
    askpass_helper=$(mktemp "${TMPDIR:-/tmp}/gas-askpass.XXXXXX") || {
      log_error "Could not create a temporary askpass helper. Aborting."
      return 1
    }
    cat > "$askpass_helper" <<'ASKPASS_EOF'
#!/usr/bin/env bash
printf '%s\n' "$GAS_ASKPASS_PASSPHRASE"
ASKPASS_EOF
    chmod 700 "$askpass_helper"
    # Guard the subshell with || so the entry scripts' `set -e` cannot abort
    # before keygen_rc is captured and the helper is removed (the issue #103
    # errexit class); the exports stay scoped to the subshell either way.
    keygen_rc=0
    (
      export GAS_ASKPASS_PASSPHRASE="$passphrase"
      export SSH_ASKPASS="$askpass_helper"
      export SSH_ASKPASS_REQUIRE=force
      export DISPLAY="${DISPLAY:-:0}"
      ssh-keygen -t ed25519 -f "$expanded_path" -C "$git_email" </dev/null
    ) || keygen_rc=$?
    rm -f "$askpass_helper"
    if [[ "$keygen_rc" -ne 0 ]]; then
      log_error "ssh-keygen failed (exit $keygen_rc) for account '$acct_id'. Aborting."
      return 1
    fi
    log_success "SSH key generated (encrypted): $expanded_path"
  fi
  echo
  echo "Add this public key to your GitHub account:"
  echo "https://github.com/settings/ssh/new"
  echo
  cat "${expanded_path}.pub"
  echo
  # Pause only on an interactive terminal — a non-TTY stdin (CI, scripts,
  # </dev/null) or --yes/--no-prompt must never block on read (F-BUG-008).
  if [[ "$no_prompt" == "true" ]] || [[ ! -t 0 ]]; then
    log_info "Non-interactive mode: add the key above to GitHub, then re-run 'gas apply' if needed."
  else
    read -rp "Press Enter after adding the key to GitHub..."
  fi
}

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

# Issue #70/#106: the shared precheck behind every SSH managed-block rewrite.
# Warns about aliases in the existing managed block that are not in
# config.json, asks before removing them in interactive mode, and records
# them in GAS_REMOVED_SSH_ALIASES for the apply summary. Returns 0 when the
# rewrite may proceed, 1 when the user chose to keep the existing block.
# Reads GAS_NO_PROMPT (issue #110) instead of a "true"/"false" string param.
gas_ssh_managed_block_precheck() {
  local no_prompt="${GAS_NO_PROMPT:-false}"

  # Issue #70: the removed-alias collector must exist even on the
  # 'gas apply <id|alias>' path, where cmd_apply returns before its own init.
  # The :- form is the repo's set -u guard and is safe on Bash 3.2, where
  # += on an unset variable is an unbound-variable error.
  GAS_REMOVED_SSH_ALIASES="${GAS_REMOVED_SSH_ALIASES:-}"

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
    log_warn "The existing managed SSH config block contains aliases not in config.json:"
    echo "$unknown_aliases" | while IFS= read -r a; do
      if [[ -n "$a" ]]; then echo "  - $a"; fi
    done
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

# Apply SSH config for all accounts
# Non-interactive behavior comes from GAS_NO_PROMPT (issue #110), read by the
# precheck directly.
apply_ssh_config() {
  require_jq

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
  ssh_key_path=$(echo "$account_json" | jq -r '.ssh_key_path')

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
    # Key doesn't exist yet — fall back to alias-based check
    if output=$(ssh -T "git@$ssh_alias" 2>&1); then
      log_success "SSH connection successful for $name"
      return 0
    elif echo "$output" | grep -q "successfully authenticated"; then
      log_success "SSH connection successful for $name"
      return 0
    else
      log_error "SSH connection failed for $name: $output"
      return 1
    fi
  fi
}
