#!/usr/bin/env bash
# SSH-config alias, hostname and key-path resolution helpers (issue #175
# split from lib/applicators/remotes.sh, F-CLEAN-004). Sourced by remotes.sh.

# HostName that ~/.ssh/config assigns to Host $1 (lowercased); empty when the
# config has no such Host entry. Used to tell GitHub aliases apart from
# deliberately configured non-GitHub hosts (issue #71 criterion 4).
#
# Memoized per host for the life of the process (issue #121): the ssh config
# cannot change mid-run, so the awk fork happens once per distinct host
# instead of once per repo. The setter variant assigns
# SSH_CONFIG_HOSTNAME_RESULT instead of printing, so callers avoid the
# command-substitution fork; the printing wrapper keeps the original
# interface. Bash 3.2 has no associative arrays, so the memo is a
# newline-separated "host<TAB>value" string searched with builtin read loops.
GAS_SSH_HOSTNAME_MEMO=""
SSH_CONFIG_HOSTNAME_RESULT=""

ssh_config_hostname_for_set() {
  local host="$1"
  SSH_CONFIG_HOSTNAME_RESULT=""
  local line_host line_val
  while IFS=$'\t' read -r line_host line_val; do
    if [[ "$line_host" == "$host" ]]; then
      SSH_CONFIG_HOSTNAME_RESULT="$line_val"
      return 0
    fi
  done <<< "$GAS_SSH_HOSTNAME_MEMO"
  local config_file="${SSH_CONFIG:-$HOME/.ssh/config}"
  local mapped=""
  if [[ -f "$config_file" ]]; then
    mapped=$(awk -v host="$host" '
      tolower($1) == "host" {
        inblock = 0
        for (i = 2; i <= NF; i++) {
          p = tolower($i)
          if (p == host || p == "*") inblock = 1
        }
        next
      }
      inblock && tolower($1) == "hostname" { print tolower($2); exit }
    ' "$config_file")
  fi
  SSH_CONFIG_HOSTNAME_RESULT="$mapped"
  GAS_SSH_HOSTNAME_MEMO+="$host"$'\t'"$mapped"$'\n'
  return 0
}

ssh_config_hostname_for() {
  ssh_config_hostname_for_set "$1"
  printf '%s\n' "$SSH_CONFIG_HOSTNAME_RESULT"
}

# Per-run alias tables (issue #121): the configured aliases and their key
# paths, built once per STATE_JSON version from the cached account
# projections (read_account_fields) instead of re-parsing the whole state
# with jq on every lookup. Bash 3.2 has no associative arrays, so the tables
# are newline-separated strings searched with builtin read loops — no forks.
# An empty state yields empty tables, matching the old guards that skipped
# the jq lookup when STATE_JSON was unset.
GAS_ALIAS_TABLES_SOURCE=""
GAS_KNOWN_ALIASES_MEMO=""
GAS_ALIAS_KEY_MEMO=""

gas_alias_tables_build() {
  if [[ "${GAS_ALIAS_TABLES_SOURCE:-}" == "${STATE_JSON:-}" ]]; then
    return 0
  fi
  GAS_KNOWN_ALIASES_MEMO=""
  GAS_ALIAS_KEY_MEMO=""
  GAS_ALIAS_TABLES_SOURCE="${STATE_JSON:-}"
  [[ -n "${STATE_JSON:-}" ]] || return 0
  local count i
  count=$(get_account_count)
  for ((i=0; i<count; i++)); do
    read_account_fields "$i" || continue
    GAS_KNOWN_ALIASES_MEMO+="$ACCT_SSH_ALIAS"$'\n'
    GAS_ALIAS_KEY_MEMO+="$ACCT_SSH_ALIAS"$'\t'"$ACCT_SSH_KEY_PATH"$'\n'
  done
  return 0
}

# True (0) when $1 is a configured gas alias in the current state.
gas_alias_is_known() {
  local host="$1" line
  gas_alias_tables_build
  while IFS= read -r line; do
    [[ "$line" == "$host" ]] && return 0
  done <<< "$GAS_KNOWN_ALIASES_MEMO"
  return 1
}

# True (0) when $2 appears as a whole line in the newline-separated list $1.
# Pure-bash membership test (issue #121): the old `echo | grep -qx` forked
# once per call.
gas_alias_list_contains() {
  local list="$1" target="$2" line
  while IFS= read -r line; do
    [[ "$line" == "$target" ]] && return 0
  done <<< "$list"
  return 1
}

# True (0) when a dotless URL host is a GitHub alias gas may rewrite
# (issue #71): a configured gas alias in config.json or a Host entry in
# ~/.ssh/config whose HostName is github.com. A dotless host with NO
# ssh-config entry and no state known-alias is NOT rewritable: it may be an
# internal host resolved via internal DNS/search domains (issue #107,
# F-BUG-011), so it is left unchanged.
# A dotted host, or a Host entry mapped to any other HostName, is NOT
# GitHub and must never be rewritten (issue #71 criterion 4).
host_is_github_alias() {
  local host="$1"
  [[ "$host" == *.* ]] && return 1
  if gas_alias_is_known "$host"; then
    return 0
  fi
  ssh_config_hostname_for_set "$host"
  local mapped="$SSH_CONFIG_HOSTNAME_RESULT"
  if [[ -n "$mapped" ]]; then
    [[ "$mapped" == "github.com" ]]
    return
  fi
  # No ssh-config entry and dotless: not known from state or mapped to
  # github.com — may be an internal host, never rewrite (issue #107)
  return 1
}

# SSH key path configured for an alias in config.json; assigns
# SSH_KEY_PATH_RESULT (empty when unknown) without a subprocess fork.
ssh_key_path_for_alias_set() {
  local alias="$1" line_alias line_key
  SSH_KEY_PATH_RESULT=""
  gas_alias_tables_build
  while IFS=$'\t' read -r line_alias line_key; do
    if [[ "$line_alias" == "$alias" ]]; then
      SSH_KEY_PATH_RESULT="$line_key"
      return 0
    fi
  done <<< "$GAS_ALIAS_KEY_MEMO"
  return 0
}

# SSH key path configured for an alias in config.json (empty when unknown).
ssh_key_path_for_alias() {
  ssh_key_path_for_alias_set "$1"
  printf '%s\n' "$SSH_KEY_PATH_RESULT"
}
