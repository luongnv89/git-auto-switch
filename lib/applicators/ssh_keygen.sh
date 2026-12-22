#!/usr/bin/env bash
# SSH key generation flow (issue #175 split from lib/applicators/ssh.sh,
# F-CLEAN-004). Sourced by ssh.sh.

# warn_no_ssh_key_path <account_id> — ssh_key_path is optional in the state;
# without it gas has no place for a key and leaves the choice of key to ssh.
warn_no_ssh_key_path() {
  log_warn "Account '$1' has no SSH key path: no key is created or selected for it, and ssh may use a default key of another account"
  log_hint "set ssh_key_path for '$1' in $CONFIG_FILE, then run 'gas apply'"
}

# Ensure SSH key exists, generate if missing
# Usage: ensure_ssh_key <account_json>
# Reads the named flag globals declared in lib/core/constants.sh (issue #110,
# F-CLEAN-003) instead of positional string params: GAS_NO_PASSPHRASE (also an
# environment/test hook) and GAS_NO_PROMPT, both set once in cmd_apply.
# Honors GAS_SSH_PASSPHRASE (non-interactive/test hook).
# Default posture: prompt for a passphrase; an empty passphrase creates an
# unencrypted key only after an explicit opt-out (logged): --no-passphrase, or
# a [y/N] confirm when the prompt is answered empty on a TTY.
# Every prompt is also skipped automatically whenever stdin is not a TTY.
ensure_ssh_key() {
  local account_json="$1"

  local ssh_key_path git_email name acct_id
  ssh_key_path=$(echo "$account_json" | jq -r '.ssh_key_path // empty')
  git_email=$(echo "$account_json" | jq -r '.git_email')
  name=$(echo "$account_json" | jq -r '.name')
  acct_id=$(echo "$account_json" | jq -r '.id')

  if [[ -z "$ssh_key_path" ]]; then
    warn_no_ssh_key_path "$acct_id"
    return 0
  fi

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

  if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
    log_info "[dry-run] Would generate an SSH key for account '$acct_id': $expanded_path"
    if [[ "$no_passphrase" != "true" && -z "${GAS_SSH_PASSPHRASE:-}" ]] &&
      [[ "$no_prompt" == "true" || ! -t 0 ]]; then
      log_warn "Without a prompt for the passphrase, 'gas apply' stops here: set GAS_SSH_PASSPHRASE or use --no-passphrase"
    fi
    return 0
  fi

  local passphrase=""
  # Set only once the user has confirmed this exact key path interactively,
  # so the issue #72 generate confirm below is not asked twice.
  local path_confirmed="false"
  if [[ "$no_passphrase" == "true" ]]; then
    log_warn "Creating UNENCRYPTED SSH key for account '$acct_id' ($name) (explicit --no-passphrase opt-out)."
  else
    if [[ -n "${GAS_SSH_PASSPHRASE:-}" ]]; then
      passphrase="$GAS_SSH_PASSPHRASE"
    elif [[ -t 0 ]] && [[ "$no_prompt" != "true" ]]; then
      # Issue #72: name the account in the passphrase prompt so the user
      # knows which account the key is being generated for.
      read -r -s -p "Enter passphrase for new SSH key for account '$acct_id' [$expanded_path] (empty for no passphrase): " passphrase
      echo
      if [[ -z "$passphrase" ]]; then
        # An empty answer on a TTY is an interactive opt-out: confirm it
        # explicitly (default No) instead of aborting. The confirm names the
        # path, so it stands in for the issue #72 generate confirm below.
        local unenc_confirm=""
        read -rp "Create an UNENCRYPTED SSH key for account '$acct_id' at $expanded_path? [y/N] " unenc_confirm
        if [[ "$unenc_confirm" != "y" && "$unenc_confirm" != "Y" ]]; then
          log_error "Aborted: no key generated for account '$acct_id'. Re-run and enter a passphrase, or use --no-passphrase."
          return 1
        fi
        no_passphrase="true"
        path_confirmed="true"
        log_warn "Creating UNENCRYPTED SSH key for account '$acct_id' ($name) (confirmed interactively)."
      else
        local confirm=""
        read -r -s -p "Confirm passphrase: " confirm
        echo
        if [[ "$passphrase" != "$confirm" ]]; then
          log_error "Passphrases do not match. Aborting."
          return 1
        fi
      fi
    else
      # Issue #72: non-interactive runs must not silently generate a key
      # for an existing account whose saved key path is missing.
      log_error "SSH key for account '$acct_id' ($name) not found at: $expanded_path"
      log_error "Cannot prompt for a passphrase (non-interactive). Fix the key path in config or set GAS_SSH_PASSPHRASE / use --no-passphrase explicitly. Aborting."
      return 1
    fi
    # Deliberate safety net (issue #15): no current path reaches it, but it
    # keeps an empty passphrase from ever meeting ssh-keygen without opt-out.
    if [[ -z "$passphrase" && "$no_passphrase" != "true" ]]; then
      log_error "Empty passphrase requires explicit --no-passphrase to create an unencrypted key. Aborting."
      return 1
    fi
  fi

  # Issue #72: interactive confirmation before generating a key for an
  # existing account whose key is missing. --no-passphrase does not skip it:
  # only the empty-passphrase confirm above, which names the same path, does.
  if [[ "$no_prompt" != "true" && -t 0 && "$path_confirmed" != "true" ]]; then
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
