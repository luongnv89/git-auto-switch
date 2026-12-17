#!/usr/bin/env bash
# Generate SSH config blocks

# Generate SSH config entry for a single account
generate_ssh_config_entry() {
  local account_json="$1"

  local ssh_alias ssh_key_path
  ssh_alias=$(echo "$account_json" | jq -r '.ssh_alias')
  ssh_key_path=$(echo "$account_json" | jq -r '.ssh_key_path')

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
    local account
    account=$(get_account_by_index "$i")
    generate_ssh_config_entry "$account"
  done

  echo "$MARKER_END"
}
