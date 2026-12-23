#!/usr/bin/env bash
# State management - load, save, validate JSON config.
#
# The account query projections live in a sibling module sourced below
# (issue #175, F-CLEAN-004), so every consumer keeps one path in:
#   lib/state/state_query.sh   account query/projection helpers

# Global state variable
STATE_JSON=""

_STATE_LIB_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/state/state_query.sh
source "$_STATE_LIB_DIR/state_query.sh"
unset _STATE_LIB_DIR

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
  # Bash 3.2 set -u rejects "${arr[@]}" on an empty array.
  for ws in ${ACCT_WORKSPACES[@]+"${ACCT_WORKSPACES[@]}"}; do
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

# _state_log_ambiguous <alias_owner> <ssh_alias> <id> — log an error when the
# SSH alias of one account is the id of another: 'gas apply <id|alias>' then
# names two accounts (issue #266). Returns 0 when it logged one.
_state_log_ambiguous() {
  [[ "$2" == "$3" ]] || return 1
  log_error "SSH alias '$2' of account '$1' is also the id of account '$3'; run 'gas update $3 --name <new-name>', or change the alias in $CONFIG_FILE"
}

# _state_workspaces_overlap <expanded_a> <expanded_b> — do two expanded
# workspace paths overlap (one inside the other)? Both sides must already be
# canonicalized through expand_path, the single canonicalizer every workspace
# comparison routes through. "/" already ends in a slash, so that slash is
# dropped first: as "//" the root would contain nothing (issue #279).
_state_workspaces_overlap() {
  local a="${1%/}/" b="${2%/}/"
  if [[ "$a" == "$b"* ]] || [[ "$b" == "$a"* ]]; then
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
    # The two lists have one entry per earlier account, so an account whose
    # alias is its own id is fine.
    for ((j=0; j<${#seen_aliases[@]}; j++)); do
      _state_log_ambiguous "$id" "$ssh_alias" "${seen_ids[$j]}" && ((errors++))
      _state_log_ambiguous "${seen_ids[$j]}" "${seen_aliases[$j]}" "$id" && ((errors++))
    done
    seen_aliases+=("$ssh_alias")
  done

  if [[ $errors -gt 0 ]]; then
    return 1
  fi

  return 0
}
