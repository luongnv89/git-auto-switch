#!/usr/bin/env bash
# Account query projections over STATE_JSON (issue #175 split from
# lib/state/state.sh, F-CLEAN-004). Sourced by state.sh, which defines
# STATE_JSON before sourcing this file.

# The projection cache is bounded by the current account count. Comparing the
# exact source string invalidates every entry after a state write without a
# checksum subprocess.
GAS_ACCOUNT_PROJECTION_CACHE=()
GAS_ACCOUNT_PROJECTION_CACHE_SOURCE=""

# Get account count
get_account_count() {
  echo "$STATE_JSON" | jq '.accounts | length'
}

# Get account by ID
get_account() {
  local id="$1"
  echo "$STATE_JSON" | jq --arg id "$id" '.accounts[] | select(.id == $id)'
}

# Get the one account with this ID, or else the one with this SSH alias. An ID
# wins over the same text used as another account's alias, whichever comes
# first in the file, so 'gas apply <id>' never applies that other account
# (issue #266).
get_account_by_id_or_alias() {
  local key="$1"
  echo "$STATE_JSON" | jq --arg key "$key" \
    'first((.accounts[] | select(.id == $key)), (.accounts[] | select(.ssh_alias == $key)))'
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

# jq filter: one account as `gas list --json` and `gas current --json` print
# it. Optional fields missing from the config become empty strings.
GAS_ACCOUNT_JSON='{
  id, name,
  git_name: (.git_name // ""),
  git_email, ssh_alias,
  ssh_key_path: (.ssh_key_path // ""),
  workspaces
}'

# Find the workspace that holds a path (for `gas current`): prints
# "<account-index><TAB><workspace as configured>", or nothing.
find_workspace_match() {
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
  # A here-string of an empty list is still one empty line, and an empty
  # workspace is a prefix of every path (issue #249).
  [[ -n "$pairs" ]] || return 0

  local idx ws expanded_ws
  while IFS=$'\t' read -r idx ws; do
    expanded_ws=$(physical_path "$(expand_path "$ws")")
    if [[ "${expanded_repo}/" == "${expanded_ws}/"* ]]; then
      printf '%s\t%s\n' "$idx" "$ws"
      return 0
    fi
  done <<< "$pairs"
  return 0
}

# Find an account index by workspace.
find_account_index_by_workspace() {
  local match
  match=$(find_workspace_match "$1")
  if [[ -n "$match" ]]; then
    printf '%s\n' "${match%%$'\t'*}"
  fi
}

# Get account JSON by workspace for callers that need the object.
find_account_by_workspace() {
  local idx
  idx=$(find_account_index_by_workspace "$1")
  [[ -n "$idx" ]] || return 0
  get_account_by_index "$idx"
}

# new_account_conflict <id> <ssh_alias> <workspaces_json> — prints the first
# reason why a new account cannot join the others, or nothing. Its id and SSH
# alias must name one account for 'gas apply <id|alias>' (issue #266), and
# validate_state fails for every account once two share an alias or a folder
# (issue #275). The caller has checked that <id> is free.
new_account_conflict() {
  local id="$1" ssh_alias="$2" workspaces_json="$3" owner
  owner=$(echo "$STATE_JSON" | jq -r --arg id "$id" 'first(.accounts[] | select(.ssh_alias == $id) | .id)')
  if [[ -n "$owner" ]]; then
    printf '%s\n' "The id '$id' is already the SSH alias of account '$owner'"
    return 0
  fi
  if account_exists "$ssh_alias"; then
    printf '%s\n' "The SSH alias '$ssh_alias' is already the id of another account"
    return 0
  fi
  owner=$(echo "$STATE_JSON" | jq -r --arg alias "$ssh_alias" 'first(.accounts[] | select(.ssh_alias == $alias) | .id)')
  if [[ -n "$owner" ]]; then
    printf '%s\n' "The SSH alias '$ssh_alias' is already the SSH alias of account '$owner'"
    return 0
  fi

  # One "<account id>\t<workspace>" line per workspace in use, the new
  # account's earlier ones included.
  local used workspace expanded other
  used=$(echo "$STATE_JSON" | jq -r '.accounts[] | .id as $id | .workspaces[] | "\($id)\t\(.)"')
  while IFS= read -r workspace; do
    expanded=$(expand_path "$workspace")
    while IFS=$'\t' read -r owner other; do
      # An empty list is still one empty line, which would overlap every path.
      [[ -n "$other" ]] || continue
      _state_workspaces_overlap "$expanded" "$(expand_path "$other")" || continue
      if [[ "$owner" == "$id" ]]; then
        printf '%s\n' "The workspaces '$other' and '$workspace' of the new account overlap"
      else
        printf '%s\n' "The workspace '$workspace' overlaps the workspace '$other' of account '$owner'"
      fi
      return 0
    done <<< "$used"
    used+=$'\n'"$id"$'\t'"$workspace"
  done < <(echo "$workspaces_json" | jq -r '.[]')
}

# Check if account ID exists
account_exists() {
  local id="$1"
  local result
  result=$(echo "$STATE_JSON" | jq -r --arg id "$id" '.accounts[] | select(.id == $id) | .id')
  [[ -n "$result" ]]
}
