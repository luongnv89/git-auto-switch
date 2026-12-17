#!/usr/bin/env bash
# Generate Git config files

# Generate .gitconfig-{id} content for account
generate_git_config_file() {
  local account_json="$1"

  local id git_name git_email ssh_key_path expanded_key_path
  id=$(echo "$account_json" | jq -r '.id')
  git_name=$(echo "$account_json" | jq -r '.git_name')
  git_email=$(echo "$account_json" | jq -r '.git_email')
  ssh_key_path=$(echo "$account_json" | jq -r '.ssh_key_path')

  # Emit-side guard (issue #95): a newline/quote in these fields would
  # inject arbitrary gitconfig directives, so validate before writing and
  # escape on emit. Load/update already enforce the same charsets; this
  # keeps a hand-crafted account JSON from ever being written raw.
  validate_account_name "$id" \
    || die "Refusing to emit gitconfig: invalid account id '$id'"
  validate_gitconfig_value "$git_name" \
    || die "Refusing to emit gitconfig for account '$id': invalid git_name '$git_name'"
  validate_email "$git_email" \
    || die "Refusing to emit gitconfig for account '$id': invalid git_email '$git_email'"
  validate_gitconfig_value "$git_email" \
    || die "Refusing to emit gitconfig for account '$id': invalid characters in git_email '$git_email'"
  if [[ -n "$ssh_key_path" ]]; then
    validate_key_path "$ssh_key_path" \
      || die "Refusing to emit gitconfig for account '$id': invalid ssh_key_path '$ssh_key_path'"
  fi

  # Escape for the gitconfig value context (identity for values that pass
  # validate_gitconfig_value; defense in depth for anything else).
  local escaped_id escaped_name escaped_email escaped_key
  escaped_id=$(escape_gitconfig_value "$id")
  escaped_name=$(escape_gitconfig_value "$git_name")
  escaped_email=$(escape_gitconfig_value "$git_email")

  # Expand ~ before quoting: git strips gitconfig quotes when parsing, so the
  # inner \" pair is what the shell sees — a literal ~ inside it would never
  # tilde-expand. The escaped quotes keep a spaced key path one argument when
  # git runs the sshCommand through a shell.
  expanded_key_path=$(expand_path "$ssh_key_path")
  escaped_key=$(escape_gitconfig_value "$expanded_key_path")

  cat <<EOF
# Git config for account: $escaped_id
# Managed by git-auto-switch

[user]
  name = $escaped_name
  email = $escaped_email

[core]
  sshCommand = "ssh -i \"$escaped_key\""
  hooksPath = $HOOKS_DIR
EOF
}

# Generate includeIf block for ~/.gitconfig
generate_git_include_block() {
  require_jq

  local output=""
  output+="$MARKER_START"$'\n'

  local account_count
  account_count=$(get_account_count)

  for ((i=0; i<account_count; i++)); do
    local account
    account=$(get_account_by_index "$i")

    local id
    id=$(echo "$account" | jq -r '.id')

    # Emit-side guard (issue #96): these lines land in the GLOBAL
    # ~/.gitconfig, so a quote/newline in the id or workspace would break
    # out of the value and affect every repo. Validate before emit and
    # escape on emit (load/update already enforce the same charsets).
    validate_account_name "$id" \
      || die "Refusing to emit includeIf for invalid account id: '$id'"

    # Get all workspaces for this account
    local workspaces_count
    workspaces_count=$(echo "$account" | jq '.workspaces | length')

    for ((j=0; j<workspaces_count; j++)); do
      local workspace
      workspace=$(echo "$account" | jq -r ".workspaces[$j]")

      validate_workspace_path "$workspace" \
        || die "Refusing to emit includeIf for account '$id': invalid workspace path '$workspace'"

      # Expand ~ for gitdir matching
      local expanded_workspace
      expanded_workspace=$(expand_path "$workspace")

      output+="[includeIf \"gitdir:$(escape_gitconfig_value "$expanded_workspace")/\"]"$'\n'
      output+="  path = ~/.gitconfig-$(escape_gitconfig_value "$id")"$'\n'
    done
  done

  output+="$MARKER_END"$'\n'

  echo "$output"
}
