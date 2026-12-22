#!/usr/bin/env bash
# Repository scan cache and git-repo discovery (issue #175 split from
# lib/applicators/remotes.sh, F-CLEAN-004). Sourced by remotes.sh.

# Repository scan cache — one `find` walk per workspace is shared by every
# caller (apply's rewrite_all_remotes, audit's cmd_audit) through a short-lived
# file under $CONFIG_DIR/cache/repo-scans/ (F-PERF-002). A cache hit younger
# than GAS_SCAN_CACHE_TTL seconds (default 300; 0 disables) reuses the
# previous list instead of re-walking the workspace. A dry run reads the cache,
# so it previews the list a real run would use, but never changes it.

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

  if ! mkdir -p "${cache_file%/*}" 2>/dev/null; then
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

# Evict scan-cache files older than the TTL (F-PERF-005, issue #125): one
# scan file per workspace would otherwise accumulate forever. Only files
# whose header epoch parses are candidates — a file this function cannot
# identify is left alone, never deleted on a guess. Always returns 0:
# eviction never fails the caller.
repo_scan_cache_prune() {
  local ttl="$1"
  local cache_dir="$CONFIG_DIR/cache/repo-scans"
  [[ -d "$cache_dir" ]] || return 0

  local now file header epoch
  now=$(date +%s)
  for file in "$cache_dir"/scan-*; do
    [[ -f "$file" ]] || continue
    IFS= read -r header < "$file" || continue
    case "$header" in
      "# gas-repo-scan v1 "*) epoch="${header##* }" ;;
      *) continue ;;
    esac
    case "$epoch" in
      ''|*[!0-9]*) continue ;;
    esac
    if (( now - epoch >= ttl )); then
      rm -f "$file" 2>/dev/null
    fi
  done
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
    # Evict scan files older than the TTL so the cache directory stays
    # bounded (F-PERF-005, issue #125).
    if [[ "${GAS_DRY_RUN:-false}" != "true" ]]; then
      repo_scan_cache_prune "$ttl"
    fi
    cache_file=$(repo_scan_cache_path "$expanded_dir")
    if repo_scan_cache_read "$cache_file" "$expanded_dir" "$ttl"; then
      return 0
    fi
  fi

  local repos
  local find_rc=0
  local find_stderr
  find_stderr=$(mktemp "${TMPDIR:-/tmp}/gas-find-stderr.XXXXXX") || return 0

  # Find .git directories, limit depth for performance. -prune keeps the walk
  # from descending into a matched .git (objects/refs/hooks), and ${git_dir%/*}
  # drops the per-repo dirname fork (F-PERF-002, issue #119).
  #
  # F-BUG-007 (issue #103): an unreadable subdirectory makes find exit 1 after
  # printing "Permission denied" to stderr. Capture that stderr in a temp file
  # instead of destroying it with 2>/dev/null, and guard the assignment with
  # || find_rc=$? so no errexit context (set -e, inherit_errexit, POSIX mode)
  # aborts the caller mid-run. A degraded walk still lists the readable
  # repositories and reports the diagnostic, and is never written to the scan
  # cache, so a partial list cannot poison later runs.
  repos=$(find "$expanded_dir" -maxdepth 5 -type d -name ".git" -prune 2>"$find_stderr" | while read -r git_dir; do
    printf '%s\n' "${git_dir%/*}"
  done) || find_rc=$?

  # find reports every unreadable directory on stderr, so a walk that wrote
  # anything there degraded — whether or not the caller's shell propagates
  # find's exit code through the pipe (pipefail). Never cache a degraded list.
  local degraded=0
  if (( find_rc != 0 )) || [[ -s "$find_stderr" ]]; then
    degraded=1
    log_warn "find_git_repos: scan of '$expanded_dir' was incomplete; repositories under unreadable directories were skipped and the result was not cached"
  fi
  if [[ -s "$find_stderr" ]]; then
    cat "$find_stderr" >&2
  fi
  rm -f "$find_stderr"

  if [[ -n "$cache_file" && "${GAS_DRY_RUN:-false}" != "true" ]] && (( degraded == 0 )); then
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
