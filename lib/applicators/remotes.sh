#!/usr/bin/env bash
# Rewrite repository remotes: URL classification and rewrite orchestration.
#
# The scan cache, alias resolution and access probing live in sibling
# modules sourced below (issue #175, F-CLEAN-004), so every consumer keeps
# one path in:
#   lib/applicators/remotes_scan.sh   repo-scan cache + repo discovery
#   lib/applicators/remotes_alias.sh  SSH-config alias/hostname/key-path helpers
#   lib/applicators/remotes_probe.sh  access probe + verdict cache + bounded drain

_REMOTES_LIB_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/applicators/remotes_scan.sh
source "$_REMOTES_LIB_DIR/remotes_scan.sh"
# shellcheck source=lib/applicators/remotes_alias.sh
source "$_REMOTES_LIB_DIR/remotes_alias.sh"
# shellcheck source=lib/applicators/remotes_probe.sh
source "$_REMOTES_LIB_DIR/remotes_probe.sh"
unset _REMOTES_LIB_DIR

# Perform `git remote set-url origin $1` after the access probe (issue #74).
# The probe runs against the resolvable github.com form of the target URL.
# Probe outcome 1 (access denied) leaves the remote unchanged and sets
# GAS_REWRITE_RESULT=broken; outcome 2 (cannot verify) warns and proceeds.
# A failed write, for example on a locked .git/config, is broken too (issue
# #242); git prints the reason itself.
# Returns 0 when the URL was set; 1 (access denied) or 2 (git could not write
# it) when it was left unchanged.
set_origin_url_checked() {
  local new_url="$1" ssh_alias="$2"
  local probe_url="$new_url"
  if [[ "$new_url" == git@*:* ]]; then
    probe_url="git@github.com:${new_url#git@*:}"
  fi
  local rc=0
  probe_remote_access "$probe_url" "$ssh_alias"
  rc=$?
  if [[ $rc -eq 1 ]]; then
    GAS_REWRITE_RESULT="broken"
    return 1
  fi
  if [[ $rc -eq 2 ]]; then
    log_warn "Could not verify that account '$ssh_alias' can access ${new_url#git@*:} — proceeding with the rewrite"
  fi
  if ! git remote set-url origin "$new_url"; then
    GAS_REWRITE_RESULT="broken"
    return 2
  fi
  return 0
}

# Classify an origin URL for rewrite_repo_remotes (F-CLEAN-001: the URL-shape
# knowledge lives here once, not in five branches).
# Sets GAS_CLASSIFY_KIND to one of:
#   "rewrite"    — GAS_CLASSIFY_NEW_URL holds the target URL and
#                  GAS_CLASSIFY_DRY_VERB / GAS_CLASSIFY_OK_VERB the per-shape
#                  log verbs. GAS_CLASSIFY_DRY_RESULT is the result a dry-run
#                  reports: "rewritten" for the git@github.com shape only
#                  (issue #74 tests pin that quirk), "" for the other shapes.
#   "skip_host"  — a non-GitHub host: GAS_CLASSIFY_HOST holds the host and
#                  GAS_CLASSIFY_LOG_HOST is "true" when the dotless-host line
#                  is logged (dotted real hostnames stay silent).
#   "skip_other" — any other URL format.
# $2 is the target ssh alias. Result globals follow the file's GAS_* convention.
classify_remote_url() {
  local origin_url="$1"
  local ssh_alias="$2"

  GAS_CLASSIFY_KIND="skip_other"
  GAS_CLASSIFY_NEW_URL=""
  GAS_CLASSIFY_DRY_VERB=""
  GAS_CLASSIFY_OK_VERB=""
  GAS_CLASSIFY_DRY_RESULT=""
  GAS_CLASSIFY_HOST=""
  GAS_CLASSIFY_LOG_HOST="false"

  # Only rewrite github.com URLs
  if [[ "$origin_url" == git@github.com:* ]]; then
    GAS_CLASSIFY_KIND="rewrite"
    GAS_CLASSIFY_NEW_URL="${origin_url/github.com/$ssh_alias}"
    GAS_CLASSIFY_DRY_VERB="Would rewrite remote"
    GAS_CLASSIFY_OK_VERB="Rewrote remote"
    GAS_CLASSIFY_DRY_RESULT="rewritten"
  elif [[ "$origin_url" == https://github.com/* ]]; then
    # Convert HTTPS to SSH (issue #74: same exclusion rules apply)
    GAS_CLASSIFY_KIND="rewrite"
    GAS_CLASSIFY_NEW_URL="git@$ssh_alias:${origin_url#https://github.com/}"
    GAS_CLASSIFY_DRY_VERB="Would convert HTTPS to SSH"
    GAS_CLASSIFY_OK_VERB="Converted HTTPS to SSH"
  elif [[ "$origin_url" == ssh://git@github.com/* ]]; then
    # Convert explicit ssh:// URLs to the same scp-style alias form
    GAS_CLASSIFY_KIND="rewrite"
    GAS_CLASSIFY_NEW_URL="git@$ssh_alias:${origin_url#ssh://git@github.com/}"
    GAS_CLASSIFY_DRY_VERB="Would convert ssh:// remote"
    GAS_CLASSIFY_OK_VERB="Converted ssh:// remote"
  elif [[ "$origin_url" =~ ^git@([a-zA-Z0-9._-]+):(.*)$ ]]; then
    # Issue #71: scp-style remote pointing at a non-github.com host.
    # If the host contains a dot it's a real hostname (gitlab.com, etc.) —
    # never touch those. If it's a bare alias (no dot), only rewrite it when
    # it is a known gas alias or ~/.ssh/config maps it to github.com;
    # any other dotless host may be a non-GitHub host and is left unchanged
    # (issue #71 criterion 4).
    local remote_host="${BASH_REMATCH[1]}"
    local remote_path="${BASH_REMATCH[2]}"
    if [[ "$remote_host" != *.* ]] && host_is_github_alias "$remote_host"; then
      # GitHub alias — rewrite to the current workspace alias.
      GAS_CLASSIFY_KIND="rewrite"
      GAS_CLASSIFY_NEW_URL="git@$ssh_alias:$remote_path"
      GAS_CLASSIFY_DRY_VERB="Would rewrite stale alias remote"
      GAS_CLASSIFY_OK_VERB="Rewrote stale alias remote"
    else
      # Real hostname (has a dot) or a non-GitHub dotless host — never change
      GAS_CLASSIFY_KIND="skip_host"
      GAS_CLASSIFY_HOST="$remote_host"
      if [[ "$remote_host" != *.* ]]; then
        GAS_CLASSIFY_LOG_HOST="true"
      fi
    fi
  elif [[ "$origin_url" =~ ^ssh://git@([a-zA-Z0-9._-]+)/(.*)$ ]]; then
    # Issue #71: ssh:// remote with a non-github.com host — same rule as the
    # scp-style branch: only GitHub-mapped bare aliases are rewritten.
    local remote_host="${BASH_REMATCH[1]}"
    local remote_path="${BASH_REMATCH[2]}"
    if [[ "$remote_host" != *.* ]] && host_is_github_alias "$remote_host"; then
      GAS_CLASSIFY_KIND="rewrite"
      GAS_CLASSIFY_NEW_URL="git@$ssh_alias:$remote_path"
      GAS_CLASSIFY_DRY_VERB="Would rewrite stale ssh:// alias remote"
      GAS_CLASSIFY_OK_VERB="Rewrote stale ssh:// alias remote"
    else
      GAS_CLASSIFY_KIND="skip_host"
      GAS_CLASSIFY_HOST="$remote_host"
      if [[ "$remote_host" != *.* ]]; then
        GAS_CLASSIFY_LOG_HOST="true"
      fi
    fi
  fi
}

# Apply one classified rewrite: the dry-run / probe / log sequence every
# rewrite shape shares, exists once here (F-CLEAN-001).
# Reads the classifier's GAS_CLASSIFY_* globals.
# $1 repo_path, $2 ssh_alias, $3 origin_url.
# Dry-run comes from the GAS_DRY_RUN named global (issue #110, F-CLEAN-003),
# set once in cmd_apply — no more "dry-run" string param.
# Sets GAS_REWRITE_RESULT exactly as the per-branch code did: a dry-run reports
# GAS_CLASSIFY_DRY_RESULT when non-empty (else stays "unchanged"), a successful
# rewrite reports "rewritten", a refused probe or a failed write leaves the
# "broken" that set_origin_url_checked set.
apply_remote_rewrite() {
  local repo_path="$1"
  local ssh_alias="$2"
  local origin_url="$3"
  local new_url="$GAS_CLASSIFY_NEW_URL"
  local dry_run="${GAS_DRY_RUN:-false}"

  if [[ "$dry_run" == "true" ]]; then
    log_info "[dry-run] $GAS_CLASSIFY_DRY_VERB in $repo_path (access not probed in dry-run)"
    log_info "  Old: $origin_url"
    log_info "  New: $new_url"
    if [[ -n "$GAS_CLASSIFY_DRY_RESULT" ]]; then
      GAS_REWRITE_RESULT="$GAS_CLASSIFY_DRY_RESULT"
    fi
    return 0
  fi
  local rc=0
  set_origin_url_checked "$new_url" "$ssh_alias" || rc=$?
  if [[ $rc -eq 0 ]]; then
    log_info "$GAS_CLASSIFY_OK_VERB in $repo_path"
    log_info "  Old: $origin_url"
    log_info "  New: $new_url"
    GAS_REWRITE_RESULT="rewritten"
  elif [[ $rc -eq 2 ]]; then
    log_warn "Git could not change the remote in $repo_path — left unchanged"
  else
    log_warn "Account '$ssh_alias' has no access to $new_url — remote in $repo_path left unchanged"
  fi
  return 0
}

# Rewrite remotes for a single repository
# Sets GAS_REWRITE_RESULT to one of: "rewritten", "skipped", "broken", "unchanged"
# Returns 0 on success (including skips), 1 on error (e.g. cannot cd).
# Dry-run behavior comes from the GAS_DRY_RUN global (issue #110), read by
# apply_remote_rewrite directly.
rewrite_repo_remotes() {
  local repo_path="$1"
  local ssh_alias="$2"

  GAS_REWRITE_RESULT="unchanged"

  # $PWD instead of $(pwd) (issue #121): same logical cwd, no subshell fork.
  local current_dir="$PWD"

  cd "$repo_path" || return 1

  # Issue #74: respect .gas-exclude — never rewrite an excluded repo
  if repo_is_excluded "$repo_path"; then
    log_info "Skipped excluded repository: $repo_path (.gas-exclude present)"
    GAS_REWRITE_RESULT="skipped"
    cd "$current_dir" || return 0
    return 0
  fi

  # Get current origin URL
  local origin_url
  origin_url=$(git remote get-url origin 2>/dev/null || echo "")

  if [[ -z "$origin_url" ]]; then
    cd "$current_dir" || return 0
    return 0
  fi

  # Already using the target alias — nothing to do
  if [[ "$origin_url" == "git@$ssh_alias:"* ]] || [[ "$origin_url" == "ssh://git@$ssh_alias/"* ]]; then
    cd "$current_dir" || return 0
    return 0
  fi

  classify_remote_url "$origin_url" "$ssh_alias"

  case "$GAS_CLASSIFY_KIND" in
    rewrite)
      apply_remote_rewrite "$repo_path" "$ssh_alias" "$origin_url"
      ;;
    skip_host)
      # Real hostname (has a dot) or a non-GitHub dotless host — never change
      if [[ "$GAS_CLASSIFY_LOG_HOST" == "true" ]]; then
        log_info "Leaving non-GitHub host '$GAS_CLASSIFY_HOST' unchanged in $repo_path"
      fi
      GAS_REWRITE_RESULT="skipped"
      ;;
    *)
      # Some other URL format — skip
      GAS_REWRITE_RESULT="skipped"
      ;;
  esac

  cd "$current_dir" || return 0
  return 0
}

# Check whether a remote URL uses an alias that is not configured in the
# current state. Emits the alias name if it is an unknown bare alias (no dot)
# that gas apply would rewrite, or nothing if the URL is fine / non-github.
# Used by audit (issue #71).
unknown_alias_in_remote() {
  local origin_url="$1"
  local known_aliases="$2"  # newline-separated list of configured aliases
  local host=""

  if [[ "$origin_url" =~ ^git@([a-zA-Z0-9._-]+): ]]; then
    host="${BASH_REMATCH[1]}"
  elif [[ "$origin_url" =~ ^ssh://git@([a-zA-Z0-9._-]+)/ ]]; then
    host="${BASH_REMATCH[1]}"
  fi
  # Dotted hosts are real hostnames; github.com needs no alias.
  if [[ -z "$host" || "$host" == *.* || "$host" == "github.com" ]]; then
    return 1
  fi
  # Check if this alias is in the known list (fork-free, issue #121)
  if gas_alias_list_contains "$known_aliases" "$host"; then
    return 1
  fi
  # Issue #169: report only a host gas apply would rewrite. host_is_github_alias
  # is the same predicate classify_remote_url and apply.sh use — a known gas
  # alias, or a Host entry ~/.ssh/config maps to github.com. A dotless host
  # with no ssh-config mapping and no known-alias state may be an internal
  # host (issue #107, F-BUG-011); apply leaves it unchanged, so audit must not
  # flag it as an unknown alias either. A Host mapped to a non-GitHub HostName
  # stays unreported (issue #71 criterion 4).
  if host_is_github_alias "$host"; then
    echo "$host"
    return 0
  fi
  return 1
}

# Rewrite all remotes in a workspace
# Dry-run comes from the GAS_DRY_RUN global (issue #110): "true" previews only.
rewrite_workspace_remotes() {
  local workspace="$1"
  local ssh_alias="$2"
  local dry_run="${GAS_DRY_RUN:-false}"

  if [[ "$dry_run" == "true" ]]; then
    log_info "[dry-run] Previewing remote changes in workspace: $workspace"
  else
    log_info "Rewriting remotes in workspace: $workspace"
  fi

  local repos
  repos=$(find_git_repos "$workspace")

  if [[ -z "$repos" ]]; then
    log_info "No repositories found in $workspace"
    return 0
  fi

  # Issue #116: pre-compute the access-probe verdicts in bounded parallel
  # batches so the serial loop below never blocks on N sequential ls-remote
  # round trips. Dry-run never probes (issue #74), so it skips the prime.
  if [[ "$dry_run" != "true" ]]; then
    gas_prime_probe_verdicts "$repos" "$ssh_alias"
  fi

  local count=0 rewritten=0 skipped=0 broken=0
  while IFS= read -r repo; do
    rewrite_repo_remotes "$repo" "$ssh_alias" || true
    ((count++)) || true
    case "${GAS_REWRITE_RESULT:-unchanged}" in
      rewritten)
        ((rewritten++)) || true
        # The remote is back on the account of the workspace: so is the key.
        drop_repo_ssh_command "$repo" "$ssh_alias"
        ;;
      skipped)   ((skipped++)) || true ;;
      broken)    ((broken++)) || true ;;
    esac
  done <<< "$repos"

  # Issue #71: report rewritten / skipped / left-broken, not just "processed"
  # Issue #74: in dry-run mode, say "would rewrite" instead of "rewritten"
  if [[ "$dry_run" == "true" ]]; then
    log_info "[dry-run] Would process $count repositories in $workspace (would rewrite: $rewritten, skipped: $skipped, broken: $broken)"
  else
    log_success "Processed $count repositories in $workspace (rewritten: $rewritten, skipped: $skipped, broken: $broken)"
  fi
}

# Rewrite remotes for all accounts
# Dry-run behavior comes from the GAS_DRY_RUN global (issue #110), read by
# rewrite_workspace_remotes directly.
rewrite_all_remotes() {
  require_jq

  local account_count
  account_count=$(get_account_count)

  for ((i=0; i<account_count; i++)); do
    # Reuse the load-time projection when possible (F-PERF-004).
    read_account_fields "$i"
    local ssh_alias="$ACCT_SSH_ALIAS" workspaces_count=${#ACCT_WORKSPACES[@]}

    for ((j=0; j<workspaces_count; j++)); do
      local workspace="${ACCT_WORKSPACES[$j]}"
      rewrite_workspace_remotes "$workspace" "$ssh_alias"
    done
  done
}
