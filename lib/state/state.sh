#!/usr/bin/env bash
# State management - load, save, validate JSON config

# Global state variable
STATE_JSON=""

# The projection cache is bounded by the current account count. Comparing the
# exact source string invalidates every entry after a state write without a
# checksum subprocess.
GAS_ACCOUNT_PROJECTION_CACHE=()
GAS_ACCOUNT_PROJECTION_CACHE_SOURCE=""

# Initialize empty state
init_state() {
  STATE_JSON=$(cat <<EOF
{
  "version": "$GAS_VERSION",
  "accounts": [],
  "metadata": {
    "created_at": "$(date -u +"%Y-%m-%dT%H:%M:%SZ")",
    "last_applied": null
  }
}
EOF
)
}

# jq program that type-checks the state file's schema and prints one
# message per violation (empty output = valid). Required: version string,
# accounts array, metadata object; each account needs string id, name,
# ssh_alias, git_email and a workspaces array of strings. Optional scalar
# fields (ssh_key_path, git_name, created_at) must be strings when present.
# shellcheck disable=SC2016  # $i/$a are jq variables inside the jq program
GAS_STATE_SCHEMA_CHECK='
  [
    (if (.version | type) != "string" then "version: expected a string, got \(.version | type)" else empty end),
    (if (.accounts | type) != "array" then "accounts: expected an array, got \(.accounts | type)" else empty end),
    (if (.metadata | type) != "object" then "metadata: expected an object, got \(.metadata | type)" else empty end),
    (if (.metadata | type) == "object"
     and (.metadata.last_applied | type) != "null"
     and (.metadata.last_applied | type) != "string"
     then "metadata.last_applied: expected a string or null, got \(.metadata.last_applied | type)" else empty end),
    (if (.accounts | type) == "array" then
       [ .accounts | to_entries[] | .key as $i | .value as $a |
         (if ($a | type) != "object" then
            "accounts[\($i)]: expected an object, got \($a | type)"
          else
            [ (if ($a.id | type) != "string" then "accounts[\($i)].id: expected a string, got \($a.id | type)" else empty end),
              (if ($a.name | type) != "string" then "accounts[\($i)].name: expected a string, got \($a.name | type)" else empty end),
              (if ($a.ssh_alias | type) != "string" then "accounts[\($i)].ssh_alias: expected a string, got \($a.ssh_alias | type)" else empty end),
              (if ($a.git_email | type) != "string" then "accounts[\($i)].git_email: expected a string, got \($a.git_email | type)" else empty end),
              (if ($a.workspaces | type) != "array" then
                 "accounts[\($i)].workspaces: expected an array, got \($a.workspaces | type)"
               else
                 [ $a.workspaces[] | select((type) != "string") | "accounts[\($i)].workspaces[]: expected string entries" ] | .[]
               end),
              (if ($a | has("ssh_key_path")) and (($a.ssh_key_path | type) != "string") then "accounts[\($i)].ssh_key_path: expected a string, got \($a.ssh_key_path | type)" else empty end),
              (if ($a | has("git_name")) and (($a.git_name | type) != "string") then "accounts[\($i)].git_name: expected a string, got \($a.git_name | type)" else empty end),
              (if ($a | has("created_at")) and (($a.created_at | type) != "string") then "accounts[\($i)].created_at: expected a string, got \($a.created_at | type)" else empty end)
            ] | .[]
          end)
       ] | .[]
     else empty end)
  ] | .[]
'

# Charset-validate the security-sensitive fields of one account (the
# ACCT_* globals populated by read_account_fields / parse_account_fields).
# Emits one log_error line per violation; returns 1 on the first problem.
validate_account_field_charsets() {
  local label="${1:-account}"

  if ! validate_account_name "$ACCT_ID"; then
    log_error "Invalid account id in $label: '$ACCT_ID' (must be alphanumeric with dashes/underscores)"
    return 1
  fi
  if ! validate_ssh_alias "$ACCT_SSH_ALIAS"; then
    log_error "Invalid SSH alias in $label: '$ACCT_SSH_ALIAS' (must be alphanumeric with dashes/underscores)"
    return 1
  fi
  if [[ -n "$ACCT_SSH_KEY_PATH" ]] && ! validate_key_path "$ACCT_SSH_KEY_PATH"; then
    log_error "Invalid SSH key path in $label: '$ACCT_SSH_KEY_PATH' (no control chars or shell metacharacters; spaces allowed)"
    return 1
  fi
  if [[ -n "$ACCT_GIT_NAME" ]] && ! validate_gitconfig_value "$ACCT_GIT_NAME"; then
    log_error "Invalid git user.name in $label: '$ACCT_GIT_NAME' (no control chars, quotes, backslashes or comment starters)"
    return 1
  fi
  if [[ -n "$ACCT_GIT_EMAIL" ]] && ! validate_gitconfig_value "$ACCT_GIT_EMAIL"; then
    log_error "Invalid git user.email in $label: '$ACCT_GIT_EMAIL' (no control chars, quotes, backslashes or comment starters)"
    return 1
  fi
  local ws
  for ws in "${ACCT_WORKSPACES[@]}"; do
    if ! validate_workspace_path "$ws"; then
      log_error "Invalid workspace path in $label: '$ws' (no quotes, backslashes or control characters)"
      return 1
    fi
  done
  return 0
}

# Load state from config file
load_state() {
  require_jq

  if [[ ! -f "$CONFIG_FILE" ]]; then
    return 1
  fi

  STATE_JSON=$(cat "$CONFIG_FILE")

  # Validate JSON
  if ! echo "$STATE_JSON" | jq empty 2>/dev/null; then
    die "Invalid JSON in config file: $CONFIG_FILE"
  fi

  # Schema/type check: a missing or typed-wrong field must fail here with a
  # clear message instead of surfacing as a raw jq error inside a command
  # substitution under set -e (issue #94).
  local schema_errors
  schema_errors=$(echo "$STATE_JSON" | jq -r "$GAS_STATE_SCHEMA_CHECK" 2>/dev/null) || schema_errors=""
  if [[ -n "$schema_errors" ]]; then
    while IFS= read -r line; do
      [[ -n "$line" ]] && log_error "  $line"
    done <<< "$schema_errors"
    die "Invalid state schema in $CONFIG_FILE (see above)"
  fi

  # Charset-validate every account's emit-bound fields so a hand-edited or
  # tampered state file can never reach the gitconfig/ssh-config emitters.
  local account_count i
  account_count=$(echo "$STATE_JSON" | jq '.accounts | length')
  for ((i=0; i<account_count; i++)); do
    read_account_fields "$i"
    if ! validate_account_field_charsets "accounts[$i] of $CONFIG_FILE"; then
      die "Invalid account field charset in $CONFIG_FILE (see above)"
    fi
  done

  return 0
}

# Save state to config file
save_state() {
  require_jq

  mkdir -p "$CONFIG_DIR"
  # State dir holds account identities and key paths — owner-only.
  chmod 700 "$CONFIG_DIR"

  # Update last_applied timestamp
  local timestamp
  timestamp=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
  STATE_JSON=$(echo "$STATE_JSON" | jq ".metadata.last_applied = \"$timestamp\"")

  # Atomic write via temp file — 0600 before rename so config.json is
  # never left world-readable by the umask.
  local tmp_file="$CONFIG_FILE.tmp"
  echo "$STATE_JSON" | jq '.' > "$tmp_file"
  chmod 600 "$tmp_file"
  mv "$tmp_file" "$CONFIG_FILE"

  log_success "State saved to $CONFIG_FILE"
}

# _state_log_duplicates <kind> <value> [seen ...] — log one
# "Duplicate <kind>: <value>" error per seen entry equal to <value> (the inline
# loop logged per match, so a value seen twice logs twice). Returns 0 when at
# least one match was logged, 1 when the value is new. Callers guard the empty
# seen list with && short-circuit: Bash 3.2 set -u rejects "${arr[@]}" on an
# empty array, so that expansion must never be reached (the 95e49b2 guard,
# kept at the call site).
_state_log_duplicates() {
  local kind="$1" value="$2"
  shift 2
  local seen found=1
  for seen in "$@"; do
    if [[ "$seen" == "$value" ]]; then
      log_error "Duplicate $kind: $value"
      found=0
    fi
  done
  return "$found"
}

# _state_workspaces_overlap <expanded_a> <expanded_b> — do two expanded
# workspace paths overlap (one inside the other)? Both sides must already be
# canonicalized through expand_path, the single canonicalizer every workspace
# comparison routes through.
_state_workspaces_overlap() {
  if [[ "$1/" == "$2/"* ]] || [[ "$2/" == "$1/"* ]]; then
    return 0
  fi
  return 1
}

# _state_check_workspace <workspace> <expanded_workspace> [seen ...] — log one
# error per seen workspace that duplicates or overlaps <workspace>, both checks
# per seen entry in loop order (the inline loop's exact order). Returns 0 when
# any error was logged, 1 when the workspace is clean. The expanded form of
# <workspace> is hoisted by the caller — invariant across the seen loop — while
# each seen entry is expanded per item.
_state_check_workspace() {
  local workspace="$1" expanded_workspace="$2"
  shift 2
  local seen_ws expanded_seen_ws found=1
  for seen_ws in "$@"; do
    if [[ "$seen_ws" == "$workspace" ]]; then
      log_error "Duplicate workspace: $workspace"
      found=0
    fi
    expanded_seen_ws=$(expand_path "$seen_ws")
    if _state_workspaces_overlap "$expanded_workspace" "$expanded_seen_ws"; then
      log_error "Overlapping workspaces: $workspace and $seen_ws"
      found=0
    fi
  done
  return "$found"
}

# Validate state structure and data
validate_state() {
  require_jq

  local errors=0

  # Check version field
  local version
  version=$(echo "$STATE_JSON" | jq -r '.version // empty')
  if [[ -z "$version" ]]; then
    log_error "Missing version field in state"
    ((errors++))
  fi

  # Check accounts array
  if ! echo "$STATE_JSON" | jq -e '.accounts | type == "array"' >/dev/null 2>&1; then
    log_error "Missing or invalid accounts array in state"
    ((errors++))
    return 1
  fi

  # Validate each account
  local account_count
  account_count=$(echo "$STATE_JSON" | jq '.accounts | length')

  local seen_ids=()
  local seen_workspaces=()
  local seen_aliases=()

  for ((i=0; i<account_count; i++)); do
    # Single jq projection: all fields + workspaces in one call (F-PERF-001)
    read_account_fields "$i"
    local id="$ACCT_ID" name="$ACCT_NAME" ssh_alias="$ACCT_SSH_ALIAS" git_email="$ACCT_GIT_EMAIL"

    # Charset validation for every emit-bound field (issue #94): a value
    # with quotes/newlines/metacharacters must never reach the emitters.
    if ! validate_account_field_charsets "account '$id'"; then
      ((errors++))
    fi

    # Required fields
    if [[ -z "$id" ]]; then
      log_error "Account at index $i missing 'id' field"
      ((errors++))
    fi

    if [[ -z "$name" ]]; then
      log_error "Account '$id' missing 'name' field"
      ((errors++))
    fi

    if [[ -z "$ssh_alias" ]]; then
      log_error "Account '$id' missing 'ssh_alias' field"
      ((errors++))
    fi

    # Check workspaces array
    local workspaces_count=${#ACCT_WORKSPACES[@]}
    if [[ $workspaces_count -eq 0 ]]; then
      log_error "Account '$id' missing 'workspaces' field or empty"
      ((errors++))
    fi

    if [[ -z "$git_email" ]]; then
      log_error "Account '$id' missing 'git_email' field"
      ((errors++))
    elif ! validate_email "$git_email"; then
      log_error "Account '$id' has invalid email: $git_email"
      ((errors++))
    fi

    # Check for duplicates
    [[ ${#seen_ids[@]} -gt 0 ]] && _state_log_duplicates "account ID" "$id" "${seen_ids[@]}" && ((errors++))
    seen_ids+=("$id")

    # Check each workspace in the account
    for ((j=0; j<workspaces_count; j++)); do
      local workspace="${ACCT_WORKSPACES[$j]}"
      local expanded_workspace
      expanded_workspace=$(expand_path "$workspace")
      [[ ${#seen_workspaces[@]} -gt 0 ]] && _state_check_workspace "$workspace" "$expanded_workspace" "${seen_workspaces[@]}" && ((errors++))
      seen_workspaces+=("$workspace")
    done

    [[ ${#seen_aliases[@]} -gt 0 ]] && _state_log_duplicates "SSH alias" "$ssh_alias" "${seen_aliases[@]}" && ((errors++))
    seen_aliases+=("$ssh_alias")
  done

  if [[ $errors -gt 0 ]]; then
    return 1
  fi

  return 0
}

# Get account count
get_account_count() {
  echo "$STATE_JSON" | jq '.accounts | length'
}

# Get account by ID
get_account() {
  local id="$1"
  echo "$STATE_JSON" | jq --arg id "$id" '.accounts[] | select(.id == $id)'
}

# Get account by ID or SSH alias (matches whichever the user passed in)
get_account_by_id_or_alias() {
  local key="$1"
  echo "$STATE_JSON" | jq --arg key "$key" \
    '.accounts[] | select(.id == $key or .ssh_alias == $key)'
}

# Get account by index
get_account_by_index() {
  local index="$1"
  echo "$STATE_JSON" | jq ".accounts[$index]"
}

# jq program for the single-projection account extraction (F-PERF-001/003/004).
# Values are codepoint-encoded so backslashes, newlines and delimiter bytes
# survive command substitution. US (\x1f) separates the six scalar fields; RS
# (\x1e) separates the scalar record, then each workspace. The unpacker decodes
# with Bash's builtin printf %b, preserving values for the emit-side validators.
GAS_ACCOUNT_PROJECTION='
  def gas_account_encode:
    (. // "" | tostring)
    | explode
    | map(
        if . == 92 then [92, 92]
        elif . == 10 then [92, 110]
        elif . == 13 then [92, 114]
        elif . == 31 then [92, 120, 49, 102]
        elif . == 30 then [92, 120, 49, 101]
        else [.]
        end)
    | flatten
    | implode;
  (([.id, .name, .ssh_alias, .ssh_key_path, .git_name, .git_email]
    | map(gas_account_encode) | join("\u001f"))
    + "\u001e"
    + (if (.workspaces | type) == "array"
       then (.workspaces | map(gas_account_encode) | join("\u001e"))
       else "" end))'

# Decode one encoded projection field into the named variable. Bash 3.2
# (macOS system bash) mis-assigns `printf -v` with %b when the argument is
# empty — it reuses the previous non-empty argument's bytes — so empty values
# are assigned through %s instead of %b (found in review of PR #148; the
# macOS CI leg caught it at test/state.bats "parse_account_fields keeps empty
# fields and multiple workspaces").
_decode_account_field() {
  local encoded="$1" target="$2"
  if [[ -n "$encoded" ]]; then
    printf -v "$target" '%b' "$encoded"
  else
    printf -v "$target" '%s' ""
  fi
}

# Unpack a projection dump (see GAS_ACCOUNT_PROJECTION) into globals:
# ACCT_ID, ACCT_NAME, ACCT_SSH_ALIAS, ACCT_SSH_KEY_PATH, ACCT_GIT_NAME,
# ACCT_GIT_EMAIL and the ACCT_WORKSPACES array.
_unpack_account_fields() {
  local data="$1"
  local scalar_data="${data%%$'\x1e'*}"
  local workspace_data=""
  if [[ "$data" == *$'\x1e'* ]]; then
    workspace_data="${data#*$'\x1e'}"
  fi

  local encoded_id="" encoded_name="" encoded_alias="" encoded_key=""
  local encoded_name_git="" encoded_email=""
  IFS=$'\x1f' read -r encoded_id encoded_name encoded_alias encoded_key encoded_name_git encoded_email <<< "$scalar_data"
  _decode_account_field "$encoded_id" ACCT_ID
  _decode_account_field "$encoded_name" ACCT_NAME
  _decode_account_field "$encoded_alias" ACCT_SSH_ALIAS
  _decode_account_field "$encoded_key" ACCT_SSH_KEY_PATH
  _decode_account_field "$encoded_name_git" ACCT_GIT_NAME
  _decode_account_field "$encoded_email" ACCT_GIT_EMAIL

  ACCT_WORKSPACES=()
  if [[ -n "$workspace_data" ]]; then
    IFS=$'\x1e' read -r -a ACCT_WORKSPACES <<< "$workspace_data"
    local i encoded_ws decoded_ws
    for ((i=0; i<${#ACCT_WORKSPACES[@]}; i++)); do
      encoded_ws="${ACCT_WORKSPACES[$i]}"
      _decode_account_field "$encoded_ws" decoded_ws
      ACCT_WORKSPACES[i]="$decoded_ws"
    done
  fi
}

# Populate the ACCT_* globals from .accounts[index] of $STATE_JSON — one jq
# call per account and state version, reused by load validation and the command.
read_account_fields() {
  local index="$1"
  case "$index" in
    ''|*[!0-9]*) return 1 ;;
  esac

  if [[ "${GAS_ACCOUNT_PROJECTION_CACHE_SOURCE:-}" != "$STATE_JSON" ]]; then
    GAS_ACCOUNT_PROJECTION_CACHE=()
    GAS_ACCOUNT_PROJECTION_CACHE_SOURCE="$STATE_JSON"
  fi

  local projection
  if [[ -n "${GAS_ACCOUNT_PROJECTION_CACHE[$index]+cached}" ]]; then
    projection="${GAS_ACCOUNT_PROJECTION_CACHE[$index]}"
  else
    projection=$(echo "$STATE_JSON" | jq -r --argjson i "$index" \
      ".accounts[\$i] | if . == null then error(\"account index out of range\") else ($GAS_ACCOUNT_PROJECTION) end") || return 1
    GAS_ACCOUNT_PROJECTION_CACHE[index]="$projection"
  fi
  _unpack_account_fields "$projection"
}

# Populate the ACCT_* globals from an account JSON object (e.g. the result of
# get_account_by_id_or_alias) — one jq call, same projection.
parse_account_fields() {
  _unpack_account_fields "$(echo "$1" | jq -r "$GAS_ACCOUNT_PROJECTION")"
}

# List all account IDs
list_account_ids() {
  echo "$STATE_JSON" | jq -r '.accounts[].id'
}

# Find an account index by workspace (for pre-commit hook and `gas current`).
find_account_index_by_workspace() {
  local repo_path="$1"
  # Both sides of the comparison go through the same two-step canonicalization
  # (expand_path, then physical_path) — the same helpers apply/audit/validate
  # and the generated hook use — so the lookup can never diverge from them,
  # and a symlinked path prefix (macOS $HOME=/var/folders/... vs git's
  # /private/var/folders/..., issue #93) cannot break the match.
  local expanded_repo
  expanded_repo=$(physical_path "$(expand_path "$repo_path")")

  # Emit one "<account-index>\t<workspace>" pair per stored workspace, then
  # canonicalize each through expand_path + physical_path — the same helpers
  # apply/audit/validate use — so this lookup can never diverge from them.
  local pairs
  pairs=$(echo "$STATE_JSON" | jq -r '
    .accounts as $accounts
    | range(0; $accounts | length) as $i
    | $accounts[$i].workspaces[]
    | "\($i)\t\(.)"
  ')

  local idx ws expanded_ws
  while IFS=$'\t' read -r idx ws; do
    expanded_ws=$(physical_path "$(expand_path "$ws")")
    if [[ "${expanded_repo}/" == "${expanded_ws}/"* ]]; then
      printf '%s\n' "$idx"
      return 0
    fi
  done <<< "$pairs"
  return 0
}

# Get account JSON by workspace for callers that need the object.
find_account_by_workspace() {
  local idx
  idx=$(find_account_index_by_workspace "$1")
  [[ -n "$idx" ]] || return 0
  get_account_by_index "$idx"
}

# Check if account ID exists
account_exists() {
  local id="$1"
  local result
  result=$(echo "$STATE_JSON" | jq -r --arg id "$id" '.accounts[] | select(.id == $id) | .id')
  [[ -n "$result" ]]
}
