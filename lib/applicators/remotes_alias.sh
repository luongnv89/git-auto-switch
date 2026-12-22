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
  local mapped="" skip_managed=0
  # A dry run leaves the managed block in the file, so skip the entry that a
  # real run has removed by now: only the user's own one counts (issue #227).
  if gas_alias_list_contains "${GAS_REMOVED_SSH_ALIASES:-}" "$host"; then
    skip_managed=1
  fi
  if [[ -f "$config_file" ]]; then
    mapped=$(awk -v host="$host" -v skip="$skip_managed" \
      -v start="$MARKER_START" -v end="$MARKER_END" '
      skip && index($0, start) { managed = 1 }
      managed { if (index($0, end)) managed = 0; next }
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
  # Local, because the audit and apply loops are in the middle of reading an
  # account's ACCT_* fields when the first alias lookup builds the tables.
  local ACCT_ID ACCT_NAME ACCT_SSH_ALIAS ACCT_SSH_KEY_PATH ACCT_GIT_NAME
  local ACCT_GIT_EMAIL ACCT_WORKSPACES=()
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
  # An alias that this run removes from the managed SSH block, where it mapped
  # to github.com, was one of gas's own: a remote that uses it is stale (issue #227).
  # Any other dotless host without an ssh-config entry is not known from state
  # or mapped to github.com — may be an internal host, never rewrite (issue #107)
  gas_alias_list_contains "${GAS_REMOVED_GITHUB_ALIASES:-}" "$host"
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

# _remote_host_is_github <url> — true when the host part of a remote URL is
# github.com, one of its subdomains, or a name like github.com-work (a common
# ssh-config alias). The path never counts: gitlab.com:o/github.com-tools is
# not a GitHub remote, and neither is github.company.com.
_remote_host_is_github() {
  local host="$1"
  if [[ "$host" == *"://"* ]]; then
    host="${host#*://}"
    host="${host%%/*}"
    host="${host##*@}"
  fi
  # scp-style user@host:path, or the port of a URL host.
  host="${host%%:*}"
  host="${host##*@}"
  case "$host" in
    */*) return 1 ;;
    github.com|*.github.com|github.com[-_]*) return 0 ;;
    *) return 1 ;;
  esac
}

# remote_fits_account <origin_url> <ssh_alias> — the remote check `gas audit`
# and `gas current` share: fails when origin is a GitHub remote that does not
# go through the account's SSH alias. An empty URL and a non-GitHub host pass.
# GAS_REMOTE_OTHER_ALIAS = the other GitHub alias the URL uses, if any.
remote_fits_account() {
  local origin_url="$1" ssh_alias="$2"
  GAS_REMOTE_OTHER_ALIAS=""
  if [[ -z "$origin_url" ]]; then
    return 0
  fi
  # Same exact-host match as rewrite_repo_remotes: an alias that only appears
  # inside another host or in the path is not this account's remote.
  if [[ "$origin_url" == "git@$ssh_alias:"* || "$origin_url" == "ssh://git@$ssh_alias/"* ]]; then
    return 0
  fi
  if _remote_host_is_github "$origin_url"; then
    return 1
  fi
  # Issue #71: detect remotes using any other GitHub alias. Only this
  # account's alias counts as known here, so another account's is reported too.
  # The helper returns 1 when there is none; || true keeps set -e from ending
  # the command there.
  GAS_REMOTE_OTHER_ALIAS=$(unknown_alias_in_remote "$origin_url" "$ssh_alias" || true)
  [[ -z "$GAS_REMOTE_OTHER_ALIAS" ]]
}

# set_repo_ssh_command <repo> <ssh_key_path> — makes the repository offer the
# key of its own account. The includeIf file of another account's workspace
# also sets core.sshCommand, and ssh offers the key it names before the one of
# the SSH alias (issue #258). gas.sshCommand records the value, so that
# drop_repo_ssh_command never removes one that the user set.
set_repo_ssh_command() {
  local repo="$1" ssh_command current
  ssh_command=$(ssh_command_for_key "$2")
  if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
    log_info "[dry-run] Would set local core.sshCommand: $ssh_command"
    return 0
  fi
  current=$(git -C "$repo" config --local core.sshCommand || true)
  if [[ -n "$current" && "$current" != "$ssh_command" &&
    "$current" != "$(git -C "$repo" config --local gas.sshCommand || true)" ]]; then
    log_warn "Replacing the local core.sshCommand: $current"
  fi
  git -C "$repo" config --replace-all core.sshCommand "$ssh_command"
  git -C "$repo" config --replace-all gas.sshCommand "$ssh_command"
  log_success "Set local core.sshCommand: $ssh_command"
}

# drop_repo_ssh_command <repo> <ssh_alias> — undoes set_repo_ssh_command for a
# repository that goes back to the account of its workspace. Without it, the
# repository would keep offering the key of the account that it no longer uses.
# While origin still uses the SSH alias of another account, because gas could
# not rewrite it, the key stays with it (issue #258).
drop_repo_ssh_command() {
  local repo="$1" ssh_alias="$2" ssh_command origin_url
  ssh_command=$(git -C "$repo" config --local gas.sshCommand) || return 0
  if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
    # No look at origin: it still has the URL that a real run rewrites first.
    if [[ "$(git -C "$repo" config --local core.sshCommand || true)" == "$ssh_command" ]]; then
      log_info "[dry-run] Would remove local core.sshCommand in $repo: $ssh_command"
    fi
    return 0
  fi
  origin_url=$(git -C "$repo" remote get-url origin 2>/dev/null || true)
  # A plain github.com remote also fails this check, but names no other alias.
  remote_fits_account "$origin_url" "$ssh_alias" || true
  [[ -z "$GAS_REMOTE_OTHER_ALIAS" ]] || return 0
  if [[ "$(git -C "$repo" config --local core.sshCommand || true)" == "$ssh_command" ]]; then
    git -C "$repo" config --local --unset-all core.sshCommand || return 0
    log_info "Removed local core.sshCommand in $repo: $ssh_command"
  fi
  git -C "$repo" config --local --unset-all gas.sshCommand || true
}
