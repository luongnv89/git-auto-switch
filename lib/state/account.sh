#!/usr/bin/env bash
# Account CRUD operations on state, with per-field input validation.
#
# The interactive prompt flow and its fix menu live in sibling modules,
# sourced next to this one by every consumer (the git-auto-switch entry
# point, test/test_helper.bash):
#   lib/state/account_prompt.sh    - interactive collection, candidate
#                                    checks and prompt_account_info
#   lib/state/account_fix_menu.sh  - the fix-menu editors and fix_account_menu

# Validate the inputs for a new account; dies on the first invalid field
validate_new_account_inputs() {
  local id="$1"
  local ssh_alias="$2"
  local git_email="$3"

  if ! validate_account_name "$id"; then
    die "Invalid account ID: $id (must be alphanumeric with dashes/underscores)"
  fi

  if ! validate_ssh_alias "$ssh_alias"; then
    die "Invalid SSH alias: $ssh_alias (must be alphanumeric with dashes/underscores)"
  fi

  if ! validate_email "$git_email"; then
    die "Invalid email format: $git_email"
  fi
}

# Per-field validator for account writes (add_account/update_account);
# dies with a clear message on the first invalid value (issue #94).
validate_account_field() {
  local field="$1"
  local value="$2"

  case "$field" in
    name)
      validate_account_name "$value" \
        || die "Invalid account name '$value' (must be alphanumeric with dashes/underscores)"
      ;;
    ssh_alias)
      validate_ssh_alias "$value" \
        || die "Invalid SSH alias '$value' (must be alphanumeric with dashes/underscores)"
      ;;
    ssh_key_path)
      validate_key_path "$value" \
        || die "Invalid SSH key path '$value' (no control chars or shell metacharacters; spaces allowed)"
      ;;
    git_name)
      validate_gitconfig_value "$value" \
        || die "Invalid git user.name '$value' (no control chars, quotes, backslashes or comment starters)"
      ;;
    git_email)
      validate_email "$value" || die "Invalid email format: $value"
      validate_gitconfig_value "$value" \
        || die "Invalid characters in git user.email '$value'"
      ;;
    workspaces)
      echo "$value" | jq -e 'type == "array" and all(.[]; (type == "string"))' >/dev/null 2>&1 \
        || die "Field 'workspaces' requires a JSON array of strings"
      local ws
      while IFS= read -r ws; do
        validate_workspace_path "$ws" \
          || die "Invalid workspace path '$ws' (no quotes, backslashes or control characters)"
      done < <(echo "$value" | jq -r '.[]')
      ;;
    *)
      die "Cannot update field '$field' (allowed: name, ssh_alias, ssh_key_path, git_name, git_email, workspaces)"
      ;;
  esac
}

# Add account to state from a single account JSON object (issue #109).
# Fields are decoded BY NAME through the same lossless projection the read
# path uses (parse_account_fields), so a caller can never silently misroute a
# value by argument order; workspaces is extracted as JSON so its array type
# and every entry reach the validator unchanged. Allowed input fields: id,
# name, ssh_alias, ssh_key_path, workspaces, git_name, git_email — created_at
# is generated here and never accepted from a caller.
add_account() {
  local account_json="$1"

  require_jq

  # Boundary check: one JSON object carrying only the writable fields.
  # Anything else dies here with a clear message instead of surfacing as a
  # raw jq error deeper in the decode or a silently dropped field.
  echo "$account_json" | jq -e '
    type == "object"
    and ((keys - ["id", "name", "ssh_alias", "ssh_key_path", "workspaces", "git_name", "git_email"]) | length == 0)
  ' >/dev/null 2>&1 \
    || die "add_account expects one account object with only these fields: id, name, ssh_alias, ssh_key_path, workspaces, git_name, git_email"

  # Decode the scalar fields by name — one jq projection, the same
  # encode/decode the read path pins (F-PERF-004) — into locals. Like every
  # read-path call, parse_account_fields populates the ACCT_* globals.
  parse_account_fields "$account_json"
  local id="$ACCT_ID"
  local name="$ACCT_NAME"
  local ssh_alias="$ACCT_SSH_ALIAS"
  local ssh_key_path="$ACCT_SSH_KEY_PATH"
  local git_name="$ACCT_GIT_NAME"
  local git_email="$ACCT_GIT_EMAIL"

  # workspaces stays JSON end to end: extracted from the object as-is, so a
  # non-array value still reaches (and fails) the validator below.
  local workspaces_json
  workspaces_json=$(echo "$account_json" | jq -c '.workspaces')

  # Validate inputs (every emit-bound field routes through its validator)
  validate_new_account_inputs "$id" "$ssh_alias" "$git_email"
  validate_account_field "ssh_key_path" "$ssh_key_path"
  validate_account_field "git_name" "$git_name"
  validate_account_field "workspaces" "$workspaces_json"

  # Check for duplicates
  if account_exists "$id"; then
    die "Account with ID '$id' already exists"
  fi
  local conflict
  conflict=$(new_account_conflict "$id" "$ssh_alias" "$workspaces_json")
  if [[ -n "$conflict" ]]; then
    die "Cannot add account '$id': $conflict" "choose another name, SSH alias or workspace"
  fi

  local timestamp
  timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")

  # Add account to state with workspaces as array
  STATE_JSON=$(echo "$STATE_JSON" | jq \
    --arg id "$id" \
    --arg name "$name" \
    --arg ssh_alias "$ssh_alias" \
    --arg ssh_key_path "$ssh_key_path" \
    --argjson workspaces "$workspaces_json" \
    --arg git_name "$git_name" \
    --arg git_email "$git_email" \
    --arg created_at "$timestamp" \
    '.accounts += [{
      id: $id,
      name: $name,
      ssh_alias: $ssh_alias,
      ssh_key_path: $ssh_key_path,
      workspaces: $workspaces,
      git_name: $git_name,
      git_email: $git_email,
      created_at: $created_at
    }]')

  log_success "Added account: $id"
}

# Remove account by ID
remove_account() {
  local id="$1"

  require_jq

  if ! account_exists "$id"; then
    die "Account with ID '$id' does not exist"
  fi

  STATE_JSON=$(echo "$STATE_JSON" | jq --arg id "$id" \
    '.accounts |= map(select(.id != $id))')

  log_success "Removed account: $id"
}

# rename_account <id> <name> — sets the name and, like 'gas add', derives the id
# from it. The new id must not be another account's SSH alias either: 'gas
# apply <id|alias>' would then find two accounts.
rename_account() {
  local id="$1" name="$2" new_id owner

  require_jq

  if ! account_exists "$id"; then
    die "Account with ID '$id' does not exist"
  fi
  validate_account_field "name" "$name"

  new_id=$(generate_id "$name")
  owner=$(echo "$STATE_JSON" | jq -r --arg id "$id" --arg new_id "$new_id" \
    'first(.accounts[] | select(.id != $id and (.id == $new_id or .ssh_alias == $new_id)) | .id)')
  if [[ -n "$owner" ]]; then
    die "Cannot rename account '$id' to '$name': account '$owner' already uses '$new_id' as its id or SSH alias" "choose another name"
  fi

  STATE_JSON=$(echo "$STATE_JSON" | jq --arg id "$id" --arg new_id "$new_id" --arg name "$name" \
    '(.accounts[] | select(.id == $id)) |= (.id = $new_id | .name = $name)')

  log_success "Renamed account: $id -> $new_id"
}

# Update account field — allowlisted fields only, with type-preserving
# writes (F-BUG-002): scalar fields stay strings via --arg, workspaces takes
# a JSON array via --argjson so the array type survives the write.
update_account() {
  local id="$1"
  local field="$2"
  local value="$3"

  require_jq

  if ! account_exists "$id"; then
    die "Account with ID '$id' does not exist"
  fi

  # Route every update through the per-field validator before writing
  # (issue #94): an invalid value must never reach the state file.
  validate_account_field "$field" "$value"

  case "$field" in
    name|ssh_alias|ssh_key_path|git_name|git_email)
      STATE_JSON=$(echo "$STATE_JSON" | jq \
        --arg id "$id" \
        --arg field "$field" \
        --arg value "$value" \
        '(.accounts[] | select(.id == $id))[$field] = $value')
      ;;
    workspaces)
      STATE_JSON=$(echo "$STATE_JSON" | jq \
        --arg id "$id" \
        --argjson value "$value" \
        '(.accounts[] | select(.id == $id)).workspaces = $value')
      ;;
  esac

  log_success "Updated $field for account: $id"
}
