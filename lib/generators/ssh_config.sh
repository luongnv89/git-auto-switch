#!/usr/bin/env bash
# Generate SSH config blocks

# Generate SSH config entry for a single account
generate_ssh_config_entry() {
  parse_account_fields "$1"
  _generate_ssh_config_entry_from_fields
}

# Emit from ACCT_* globals so indexed callers do not re-parse account JSON.
_generate_ssh_config_entry_from_fields() {
  local ssh_alias="$ACCT_SSH_ALIAS" ssh_key_path="$ACCT_SSH_KEY_PATH"

  # Emit-side guard (issue #97): a newline in the alias or key path would
  # inject arbitrary ssh directives (e.g. ProxyCommand) that execute on
  # `ssh git@<alias>`. Validate before writing; the value is emitted
  # through ssh_config_quote_value so it stays a single token.
  validate_ssh_alias "$ssh_alias" \
    || die "Refusing to emit ssh config: invalid alias '$ssh_alias'"
  if [[ -n "$ssh_key_path" ]]; then
    validate_key_path "$ssh_key_path" \
      || die "Refusing to emit ssh config for alias '$ssh_alias': invalid IdentityFile path '$ssh_key_path'"
  fi

  cat <<EOF
Host $ssh_alias
  HostName github.com
  User git
  IdentityFile $(ssh_config_quote_value "$ssh_key_path")
  IdentitiesOnly yes

EOF
}

# Generate complete SSH config block for all accounts
generate_ssh_config() {
  require_jq

  echo "$MARKER_START"
  echo "# Managed by git-auto-switch - DO NOT EDIT"
  echo

  local account_count
  account_count=$(get_account_count)

  for ((i=0; i<account_count; i++)); do
    read_account_fields "$i"
    _generate_ssh_config_entry_from_fields
  done

  echo "$MARKER_END"
}
