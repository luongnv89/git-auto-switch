#!/usr/bin/env bash
# Rewrite repository remotes

# Repository scan cache — one `find` walk per workspace is shared by every
# caller (apply's rewrite_all_remotes, audit's cmd_audit) through a short-lived
# file under $CONFIG_DIR/cache/repo-scans/ (F-PERF-002). A cache hit younger
# than GAS_SCAN_CACHE_TTL seconds (default 300; 0 disables) reuses the
# previous list instead of re-walking the workspace.

# Path of the per-workspace scan cache file, keyed on the expanded workspace
# path. cksum keeps the name filesystem-safe; the recorded workspace inside the
# file is what actually validates a hit, so a hash collision only ever costs a
# re-walk, never wrong results.
repo_scan_cache_path() {
  local expanded_dir="$1"
  local key
  key=$(printf '%s' "$expanded_dir" | cksum | tr ' ' '-')
  printf '%s\n' "$CONFIG_DIR/cache/repo-scans/scan-$key"
}

# Emit the cached repository list iff it names this workspace and is younger
# than the TTL. Returns 0 on a hit, 1 on a miss.
repo_scan_cache_read() {
  local cache_file="$1"
  local expanded_dir="$2"
  local ttl="$3"

  if [[ ! -f "$cache_file" ]]; then
    return 1
  fi

  local header recorded_dir
  {
    IFS= read -r header
    IFS= read -r recorded_dir
  } < "$cache_file" || return 1

  # Header format: "# gas-repo-scan v1 <epoch>"
  if [[ "$header" != "# gas-repo-scan v1 "* ]]; then
    return 1
  fi
  local epoch="${header##* }"
  if [[ ! "$epoch" =~ ^[0-9]+$ ]]; then
    return 1
  fi
  if [[ "$recorded_dir" != "$expanded_dir" ]]; then
    return 1
  fi

  local now
  now=$(date +%s)
  if (( now - epoch >= ttl )); then
    return 1
  fi

  tail -n +3 "$cache_file"
}

# Write the repository list for a workspace atomically (tmp + mv). A cache
# failure never fails the caller — the scan result was already produced.
repo_scan_cache_write() {
  local cache_file="$1"
  local expanded_dir="$2"
  local repos="$3"

  if ! mkdir -p "$(dirname "$cache_file")" 2>/dev/null; then
    return 0
  fi

  local tmp_file="${cache_file}.$$.tmp"
  if {
    printf '# gas-repo-scan v1 %s\n' "$(date +%s)"
    printf '%s\n' "$expanded_dir"
    if [[ -n "$repos" ]]; then
      printf '%s\n' "$repos"
    fi
  } > "$tmp_file" 2>/dev/null && mv -f "$tmp_file" "$cache_file" 2>/dev/null; then
    return 0
  fi
  rm -f "$tmp_file" 2>/dev/null
  return 0
}

# Find all git repositories in a directory
find_git_repos() {
  local directory="$1"
  local expanded_dir
  expanded_dir=$(expand_path "$directory")
  expanded_dir="${expanded_dir%/}"

  if [[ ! -d "$expanded_dir" ]]; then
    return 0
  fi

  # Serve the scan from the cache when fresh so apply + audit --fix walk each
  # workspace once (F-PERF-002); GAS_SCAN_CACHE_TTL=0 disables the cache.
  local ttl="${GAS_SCAN_CACHE_TTL:-300}"
  local cache_file=""
  if [[ "$ttl" =~ ^[0-9]+$ ]] && (( ttl > 0 )); then
    cache_file=$(repo_scan_cache_path "$expanded_dir")
    if repo_scan_cache_read "$cache_file" "$expanded_dir" "$ttl"; then
      return 0
    fi
  fi

  local repos
  # Find .git directories, limit depth for performance
  repos=$(find "$expanded_dir" -maxdepth 5 -type d -name ".git" 2>/dev/null | while read -r git_dir; do
    dirname "$git_dir"
  done)

  if [[ -n "$cache_file" ]]; then
    repo_scan_cache_write "$cache_file" "$expanded_dir" "$repos"
  fi

  if [[ -n "$repos" ]]; then
    printf '%s\n' "$repos"
  fi
  return 0
}

# Check if a repository is excluded from gas management.
# A repo is excluded when it contains a .gas-exclude file in its root (issue #74).
repo_is_excluded() {
  local repo_path="$1"
  [[ -f "$repo_path/.gas-exclude" ]]
}

# HostName that ~/.ssh/config assigns to Host $1 (lowercased); empty when the
# config has no such Host entry. Used to tell GitHub aliases apart from
# deliberately configured non-GitHub hosts (issue #71 criterion 4).
ssh_config_hostname_for() {
  local host="$1"
  local config_file="${SSH_CONFIG:-$HOME/.ssh/config}"
  [[ -f "$config_file" ]] || return 0
  awk -v host="$host" '
    tolower($1) == "host" {
      inblock = 0
      for (i = 2; i <= NF; i++) {
        p = tolower($i)
        if (p == host || p == "*") inblock = 1
      }
      next
    }
    inblock && tolower($1) == "hostname" { print tolower($2); exit }
  ' "$config_file"
}

# True (0) when a dotless URL host is a GitHub alias gas may rewrite: either a
# configured gas alias in config.json, or a Host entry in ~/.ssh/config whose
# HostName is github.com. Any other dotless host (e.g. git@gitlab:...) is NOT
# GitHub and must never be rewritten (issue #71 criterion 4).
host_is_github_alias() {
  local host="$1"
  [[ "$host" == *.* ]] && return 1
  if [[ -n "${STATE_JSON:-}" ]] && printf '%s' "$STATE_JSON" | jq -e --arg h "$host" \
      '[.accounts[] | select(.ssh_alias == $h)] | length > 0' >/dev/null 2>&1; then
    return 0
  fi
  [[ "$(ssh_config_hostname_for "$host")" == "github.com" ]]
}

# SSH key path configured for an alias in config.json (empty when unknown).
ssh_key_path_for_alias() {
  local alias="$1"
  [[ -n "${STATE_JSON:-}" ]] || return 0
  printf '%s' "$STATE_JSON" | jq -r --arg a "$alias" \
    '.accounts[] | select(.ssh_alias == $a) | .ssh_key_path' 2>/dev/null | head -n1
}

# Bounded access probe (issue #74): can the workspace account actually read
# the repository at $1? Runs `git ls-remote` with GIT_SSH_COMMAND pinned to
# the account's key (-F /dev/null -o IdentitiesOnly=yes, BatchMode so it can
# never hang on a prompt). Returns 0 when access works. Skipped (returns 0)
# in dry-run previews, when GAS_REMOTE_ACCESS_CHECK=false (offline runs), or
# when the account key does not exist yet — there is nothing to probe with.
probe_remote_access() {
  local url="$1" alias="$2"
  if [[ "${GAS_REMOTE_ACCESS_CHECK:-true}" == "false" ]]; then
    return 0
  fi
  local key expanded_key
  key=$(ssh_key_path_for_alias "$alias")
  [[ -n "$key" ]] || return 0
  expanded_key=$(expand_path "$key")
  [[ -f "$expanded_key" ]] || return 0
  local ssh_cmd="ssh -F /dev/null -i $expanded_key -o IdentitiesOnly=yes -o IdentityAgent=none -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new"
  GIT_SSH_COMMAND="$ssh_cmd" git ls-remote "$url" >/dev/null 2>&1
}

# Perform `git remote set-url origin $1` after the access probe. On probe
# failure the remote is left unchanged and GAS_REWRITE_RESULT=broken.
# Returns 0 when the URL was set, 1 when it was left unchanged.
set_origin_url_checked() {
  local new_url="$1" ssh_alias="$2"
  if ! probe_remote_access "$new_url" "$ssh_alias"; then
    GAS_REWRITE_RESULT="broken"
    return 1
  fi
  git remote set-url origin "$new_url"
  return 0
}

# Rewrite remotes for a single repository
# Sets GAS_REWRITE_RESULT to one of: "rewritten", "skipped", "broken", "unchanged"
# Returns 0 on success (including skips), 1 on error (e.g. cannot cd).
# $3 (optional): "dry-run" — preview only, do not change anything (issue #74)
rewrite_repo_remotes() {
  local repo_path="$1"
  local ssh_alias="$2"
  local dry_run="${3:-false}"

  GAS_REWRITE_RESULT="unchanged"

  local current_dir
  current_dir=$(pwd)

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

  # Only rewrite github.com URLs
  if [[ "$origin_url" == git@github.com:* ]]; then
    local new_url="${origin_url/github.com/$ssh_alias}"
    if [[ "$dry_run" == "dry-run" ]]; then
      log_info "[dry-run] Would rewrite remote in $repo_path (access not probed in dry-run)"
      log_info "  Old: $origin_url"
      log_info "  New: $new_url"
    elif set_origin_url_checked "$new_url" "$ssh_alias"; then
      log_info "Rewrote remote in $repo_path"
      log_info "  Old: $origin_url"
      log_info "  New: $new_url"
      GAS_REWRITE_RESULT="rewritten"
    else
      log_warn "Account '$ssh_alias' has no access to $new_url — remote in $repo_path left unchanged"
      cd "$current_dir" || return 0
      return 0
    fi
    GAS_REWRITE_RESULT="rewritten"
  elif [[ "$origin_url" == https://github.com/* ]]; then
    # Convert HTTPS to SSH (issue #74: same exclusion rules apply)
    local repo_part="${origin_url#https://github.com/}"
    local new_url="git@$ssh_alias:$repo_part"
    if [[ "$dry_run" == "dry-run" ]]; then
      log_info "[dry-run] Would convert HTTPS to SSH in $repo_path (access not probed in dry-run)"
      log_info "  Old: $origin_url"
      log_info "  New: $new_url"
    elif set_origin_url_checked "$new_url" "$ssh_alias"; then
      log_info "Converted HTTPS to SSH in $repo_path"
      log_info "  Old: $origin_url"
      log_info "  New: $new_url"
      GAS_REWRITE_RESULT="rewritten"
    else
      log_warn "Account '$ssh_alias' has no access to $new_url — remote in $repo_path left unchanged"
      cd "$current_dir" || return 0
      return 0
    fi
  elif [[ "$origin_url" == ssh://git@github.com/* ]]; then
    # Convert explicit ssh:// URLs to the same scp-style alias form
    local repo_part="${origin_url#ssh://git@github.com/}"
    local new_url="git@$ssh_alias:$repo_part"
    if [[ "$dry_run" == "dry-run" ]]; then
      log_info "[dry-run] Would convert ssh:// remote in $repo_path (access not probed in dry-run)"
      log_info "  Old: $origin_url"
      log_info "  New: $new_url"
    elif set_origin_url_checked "$new_url" "$ssh_alias"; then
      log_info "Converted ssh:// remote in $repo_path"
      log_info "  Old: $origin_url"
      log_info "  New: $new_url"
      GAS_REWRITE_RESULT="rewritten"
    else
      log_warn "Account '$ssh_alias' has no access to $new_url — remote in $repo_path left unchanged"
      cd "$current_dir" || return 0
      return 0
    fi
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
      local new_url="git@$ssh_alias:$remote_path"
      if [[ "$dry_run" == "dry-run" ]]; then
        log_info "[dry-run] Would rewrite stale alias remote in $repo_path (access not probed in dry-run)"
        log_info "  Old: $origin_url"
        log_info "  New: $new_url"
      elif set_origin_url_checked "$new_url" "$ssh_alias"; then
        log_info "Rewrote stale alias remote in $repo_path"
        log_info "  Old: $origin_url"
        log_info "  New: $new_url"
        GAS_REWRITE_RESULT="rewritten"
      else
        log_warn "Account '$ssh_alias' has no access to $new_url — remote in $repo_path left unchanged"
        cd "$current_dir" || return 0
        return 0
      fi
    else
      # Real hostname (has a dot) or a non-GitHub dotless host — never change
      if [[ "$remote_host" != *.* ]]; then
        log_info "Leaving non-GitHub host '$remote_host' unchanged in $repo_path"
      fi
      GAS_REWRITE_RESULT="skipped"
      cd "$current_dir" || return 0
      return 0
    fi
  elif [[ "$origin_url" =~ ^ssh://git@([a-zA-Z0-9._-]+)/(.*)$ ]]; then
    # Issue #71: ssh:// remote with a non-github.com host — same rule as the
    # scp-style branch: only GitHub-mapped bare aliases are rewritten.
    local remote_host="${BASH_REMATCH[1]}"
    local remote_path="${BASH_REMATCH[2]}"
    if [[ "$remote_host" != *.* ]] && host_is_github_alias "$remote_host"; then
      local new_url="git@$ssh_alias:$remote_path"
      if [[ "$dry_run" == "dry-run" ]]; then
        log_info "[dry-run] Would rewrite stale ssh:// alias remote in $repo_path (access not probed in dry-run)"
        log_info "  Old: $origin_url"
        log_info "  New: $new_url"
      elif set_origin_url_checked "$new_url" "$ssh_alias"; then
        log_info "Rewrote stale ssh:// alias remote in $repo_path"
        log_info "  Old: $origin_url"
        log_info "  New: $new_url"
        GAS_REWRITE_RESULT="rewritten"
      else
        log_warn "Account '$ssh_alias' has no access to $new_url — remote in $repo_path left unchanged"
        cd "$current_dir" || return 0
        return 0
      fi
    else
      if [[ "$remote_host" != *.* ]]; then
        log_info "Leaving non-GitHub host '$remote_host' unchanged in $repo_path"
      fi
      GAS_REWRITE_RESULT="skipped"
      cd "$current_dir" || return 0
      return 0
    fi
  else
    # Some other URL format — skip
    GAS_REWRITE_RESULT="skipped"
    cd "$current_dir" || return 0
    return 0
  fi

  cd "$current_dir" || return 0
  return 0
}

# Check whether a remote URL uses an alias that is not configured in the
# current state. Emits the alias name if it is an unknown bare alias (no dot)
# that is not deliberately configured as a non-GitHub host in ~/.ssh/config,
# or nothing if the URL is fine / non-github. Used by audit (issue #71).
unknown_alias_in_remote() {
  local origin_url="$1"
  local known_aliases="$2"  # newline-separated list of configured aliases

  if [[ "$origin_url" =~ ^git@([a-zA-Z0-9._-]+): ]]; then
    local host="${BASH_REMATCH[1]}"
    if [[ "$host" != *.* && "$host" != "github.com" ]]; then
      # Check if this alias is in the known list
      if ! echo "$known_aliases" | grep -qx "$host"; then
        # A Host that ~/.ssh/config explicitly maps to a non-GitHub
        # HostName is deliberately not GitHub (issue #71 criterion 4) —
        # not a stale gas alias, so do not report it.
        local mapped
        mapped=$(ssh_config_hostname_for "$host")
        if [[ -n "$mapped" && "$mapped" != "github.com" ]]; then
          return 1
        fi
        echo "$host"
        return 0
      fi
    fi
  elif [[ "$origin_url" =~ ^ssh://git@([a-zA-Z0-9._-]+)/ ]]; then
    local host="${BASH_REMATCH[1]}"
    if [[ "$host" != *.* && "$host" != "github.com" ]]; then
      if ! echo "$known_aliases" | grep -qx "$host"; then
        local mapped
        mapped=$(ssh_config_hostname_for "$host")
        if [[ -n "$mapped" && "$mapped" != "github.com" ]]; then
          return 1
        fi
        echo "$host"
        return 0
      fi
    fi
  fi
  return 1
}

# Rewrite all remotes in a workspace
# $3 (optional): "dry-run" — preview only (issue #74)
rewrite_workspace_remotes() {
  local workspace="$1"
  local ssh_alias="$2"
  local dry_run="${3:-false}"

  if [[ "$dry_run" == "dry-run" ]]; then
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

  local count=0 rewritten=0 skipped=0 broken=0
  while IFS= read -r repo; do
    rewrite_repo_remotes "$repo" "$ssh_alias" "$dry_run" || true
    ((count++)) || true
    case "${GAS_REWRITE_RESULT:-unchanged}" in
      rewritten) ((rewritten++)) || true ;;
      skipped)   ((skipped++)) || true ;;
      broken)    ((broken++)) || true ;;
    esac
  done <<< "$repos"

  # Issue #71: report rewritten / skipped / left-broken, not just "processed"
  # Issue #74: in dry-run mode, say "would rewrite" instead of "rewritten"
  if [[ "$dry_run" == "dry-run" ]]; then
    log_info "[dry-run] Would process $count repositories in $workspace (would rewrite: $rewritten, skipped: $skipped, broken: $broken)"
  else
    log_success "Processed $count repositories in $workspace (rewritten: $rewritten, skipped: $skipped, broken: $broken)"
  fi
}

# Rewrite remotes for all accounts
# $1 (optional): "dry-run" — preview only (issue #74)
rewrite_all_remotes() {
  require_jq
  local dry_run="${1:-false}"

  local account_count
  account_count=$(get_account_count)

  for ((i=0; i<account_count; i++)); do
    local account
    account=$(get_account_by_index "$i")

    local ssh_alias workspaces_count
    ssh_alias=$(echo "$account" | jq -r '.ssh_alias')
    workspaces_count=$(echo "$account" | jq '.workspaces | length')

    for ((j=0; j<workspaces_count; j++)); do
      local workspace
      workspace=$(echo "$account" | jq -r ".workspaces[$j]")
      rewrite_workspace_remotes "$workspace" "$ssh_alias" "$dry_run"
    done
  done
}
