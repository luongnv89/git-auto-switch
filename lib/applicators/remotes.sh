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
    repo_scan_cache_prune "$ttl"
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

  if [[ -n "$cache_file" ]] && (( degraded == 0 )); then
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

# Bounded access probe (issue #74): can the workspace account actually read
# the repository at $1? $1 must be the RESOLVABLE github.com form of the
# target URL (git@github.com:<path>) — an alias URL probed with -F /dev/null
# can never resolve. Runs `git ls-remote` with GIT_SSH_COMMAND pinned to the
# account's key (-F /dev/null -o IdentitiesOnly=yes -o BatchMode=yes so it can
# never hang on a prompt) and StrictHostKeyChecking=yes — never accept-new;
# the github.com host key must already be pinned in known_hosts (the repo's
# fingerprint trust model, see ensure_github_known_hosts).
# Return codes: 0 = access confirmed (rewrite); 1 = access denied
# ('Repository not found' / access denied / 403/404 — leave unchanged, broken);
# 2 = cannot verify (key not registered 'Permission denied (publickey)', DNS or
# network errors, host-key verification failure) — warn and proceed with the
# rewrite (pre-#74 behavior) so offline runs stay green.
# Skipped (returns 0) when GAS_REMOTE_ACCESS_CHECK=false (offline harnesses)
# or when the account key does not exist yet — nothing to probe with.
#
# This is the RAW probe: it always runs the ls-remote (subject to the
# early-outs above) and never consults or writes the verdict cache. The
# cached entry point is probe_remote_access below.
probe_remote_access_raw() {
  local url="$1" alias="$2"
  if [[ "${GAS_REMOTE_ACCESS_CHECK:-true}" == "false" ]]; then
    return 0
  fi
  local key expanded_key
  ssh_key_path_for_alias_set "$alias"
  key="$SSH_KEY_PATH_RESULT"
  [[ -n "$key" ]] || return 0
  expanded_key=$(expand_path "$key")
  [[ -f "$expanded_key" ]] || return 0
  # Pin github.com's host key before trusting the connection (best effort:
  # if the pinned keys cannot be fetched, the probe below fails with 'Host
  # key verification failed' and is classified as cannot-verify).
  local known_hosts_file="${GAS_SSH_KNOWN_HOSTS:-$HOME/.ssh/known_hosts}"
  if ! grep -q "^github.com " "$known_hosts_file" 2>/dev/null; then
    ensure_github_known_hosts >/dev/null 2>&1 || true
  fi
  # The key path is quoted as ONE shell word (issue #98): unquoted, a
  # spaced path word-splits and `;`/`$()`/backticks in a path would inject
  # commands into the shell that runs GIT_SSH_COMMAND. validate_key_path
  # rejects those metacharacters at input; shell_quote_word is the
  # emit-side guard.
  local quoted_key ssh_cmd
  quoted_key=$(shell_quote_word "$expanded_key")
  ssh_cmd="ssh -F /dev/null -i $quoted_key -o IdentitiesOnly=yes -o IdentityAgent=none -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=yes"
  local err rc
  err=$(GIT_SSH_COMMAND="$ssh_cmd" git ls-remote "$url" 2>&1 >/dev/null)
  rc=$?
  if [[ $rc -eq 0 ]]; then
    return 0
  fi
  local lower
  lower=$(printf '%s' "$err" | tr '[:upper:]' '[:lower:]')
  if printf '%s' "$lower" | grep -qE "repository not found|access denied|403|404|do not have access|permission denied to"; then
    return 1
  fi
  return 2
}

# --- Probe verdict cache (issue #116) ---------------------------------------

# Per-run memo of probe verdicts: newline-separated "url|key<TAB>rc" lines in
# GAS_PROBE_MEMO. Consulted first — a repeat probe of the same (url, key)
# inside one run never forks or touches the network.
GAS_PROBE_MEMO=""
GAS_PROBE_MEMO_RC=""
GAS_PROBE_CACHE_RC=""

# Persistent verdict cache under $CONFIG_DIR/cache/probe-verdicts/, keyed on
# the full probe URL + expanded key path. Access is per repository (issue
# #74), so the key must include the repo path — a host-only verdict would
# rewrite repositories the account cannot access. Entries live
# GAS_PROBE_CACHE_TTL seconds (default 300; 0 disables both the persistent
# cache and the per-run memo, mirroring GAS_SCAN_CACHE_TTL). The TTL is
# validated inline at each use (no helper fork): numeric, default 300.

gas_probe_memo_get() {
  local key="$1" line_key line_rc
  GAS_PROBE_MEMO_RC=""
  while IFS=$'\t' read -r line_key line_rc; do
    if [[ "$line_key" == "$key" ]]; then
      GAS_PROBE_MEMO_RC="$line_rc"
      return 0
    fi
  done <<< "$GAS_PROBE_MEMO"
  return 1
}

gas_probe_memo_put() {
  GAS_PROBE_MEMO+="$1"$'\t'"$2"$'\n'
  return 0
}

gas_probe_cache_path() {
  local url="$1" key="$2" sum
  sum=$(printf '%s' "$url|$key" | cksum | tr ' ' '-')
  printf '%s\n' "$CONFIG_DIR/cache/probe-verdicts/probe-$sum"
}

# Read a persistent verdict; sets GAS_PROBE_CACHE_RC and returns 0 on a fresh
# hit whose recorded url+key match (a cksum collision only costs a re-probe,
# never a wrong verdict).
gas_probe_cache_read() {
  local url="$1" key="$2" ttl
  ttl="${GAS_PROBE_CACHE_TTL:-300}"
  case "$ttl" in ''|*[!0-9]*) ttl=300 ;; esac
  (( ttl > 0 )) || return 1
  local cache_file
  cache_file=$(gas_probe_cache_path "$url" "$key")
  [[ -f "$cache_file" ]] || return 1
  local header rc recorded_url recorded_key epoch now
  {
    IFS= read -r header
    IFS= read -r rc
    IFS= read -r recorded_url
    IFS= read -r recorded_key
  } < "$cache_file" || return 1
  [[ "$header" == "# gas-probe-verdict v1 "* ]] || return 1
  epoch="${header##* }"
  case "$epoch" in ''|*[!0-9]*) return 1 ;; esac
  [[ "$recorded_url" == "$url" && "$recorded_key" == "$key" ]] || return 1
  case "$rc" in ''|*[!0-9]*) return 1 ;; esac
  now=$(date +%s)
  (( now - epoch >= ttl )) && return 1
  GAS_PROBE_CACHE_RC="$rc"
  return 0
}

# Write a verdict atomically (tmp + mv). A cache failure never fails the
# caller — the probe result was already produced. The tmp name carries
# $RANDOM because parallel drain workers can write concurrently.
gas_probe_cache_write() {
  local url="$1" key="$2" rc="$3" ttl
  ttl="${GAS_PROBE_CACHE_TTL:-300}"
  case "$ttl" in ''|*[!0-9]*) ttl=300 ;; esac
  (( ttl > 0 )) || return 0
  local cache_file
  cache_file=$(gas_probe_cache_path "$url" "$key")
  mkdir -p "${cache_file%/*}" 2>/dev/null || return 0
  local tmp_file="${cache_file}.$$.$RANDOM.tmp"
  if {
    printf '# gas-probe-verdict v1 %s\n' "$(date +%s)"
    printf '%s\n' "$rc"
    printf '%s\n' "$url"
    printf '%s\n' "$key"
  } > "$tmp_file" 2>/dev/null && mv -f "$tmp_file" "$cache_file" 2>/dev/null; then
    return 0
  fi
  rm -f "$tmp_file" 2>/dev/null
  return 0
}

# Evict probe-verdict files older than the TTL so the cache directory stays
# bounded (same retention convention as the repo-scan cache, issue #125).
# Always returns 0: eviction never fails the caller.
gas_probe_cache_prune() {
  local ttl="$1"
  local cache_dir="$CONFIG_DIR/cache/probe-verdicts"
  [[ -d "$cache_dir" ]] || return 0
  local now file header epoch
  now=$(date +%s)
  for file in "$cache_dir"/probe-*; do
    [[ -f "$file" ]] || continue
    IFS= read -r header < "$file" || continue
    case "$header" in
      "# gas-probe-verdict v1 "*) epoch="${header##* }" ;;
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

# Cached entry point (issue #116): per-run memo, then the persistent TTL
# cache, then the raw probe. Only real probe verdicts (0/1/2) are cached;
# the early-out paths (check disabled, key missing) return before any cache
# lookup so a key that appears mid-run is still honored.
probe_remote_access() {
  local url="$1" alias="$2"
  if [[ "${GAS_REMOTE_ACCESS_CHECK:-true}" == "false" ]]; then
    return 0
  fi
  local key expanded_key
  ssh_key_path_for_alias_set "$alias"
  key="$SSH_KEY_PATH_RESULT"
  [[ -n "$key" ]] || return 0
  expanded_key=$(expand_path "$key")
  [[ -f "$expanded_key" ]] || return 0
  local ttl memo_key rc
  ttl="${GAS_PROBE_CACHE_TTL:-300}"
  case "$ttl" in ''|*[!0-9]*) ttl=300 ;; esac
  if (( ttl > 0 )); then
    memo_key="$url|$expanded_key"
    if gas_probe_memo_get "$memo_key"; then
      return "$GAS_PROBE_MEMO_RC"
    fi
    if gas_probe_cache_read "$url" "$expanded_key"; then
      rc="$GAS_PROBE_CACHE_RC"
      gas_probe_memo_put "$memo_key" "$rc"
      return "$rc"
    fi
  fi
  rc=0
  probe_remote_access_raw "$url" "$alias" || rc=$?
  if (( ttl > 0 )); then
    gas_probe_memo_put "$memo_key" "$rc"
    gas_probe_cache_write "$url" "$expanded_key" "$rc"
  fi
  return "$rc"
}

# --- Bounded parallel probe drain (issue #116) -------------------------------

# Emit one "probe_url<TAB>alias" request per repo in the newline-separated
# list $1 that the serial rewrite path would probe for alias $2. This is an
# over-approximation by design: a request the serial path never consumes
# only costs one cached verdict, while a missing request falls back to a
# serial probe (correct, just slow). Keep the URL patterns in sync with
# rewrite_repo_remotes — the drain tests assert the two agree.
gas_probe_requests_for_repos() {
  local repos="$1" ssh_alias="$2"
  local repo origin_url host path
  while IFS= read -r repo; do
    [[ -n "$repo" ]] || continue
    repo_is_excluded "$repo" && continue
    origin_url=$(git -C "$repo" remote get-url origin 2>/dev/null) || continue
    [[ -n "$origin_url" ]] || continue
    # Already on the target alias — the serial path rewrites nothing.
    [[ "$origin_url" == "git@$ssh_alias:"* || "$origin_url" == "ssh://git@$ssh_alias/"* ]] && continue
    case "$origin_url" in
      git@github.com:*)
        printf 'git@github.com:%s\t%s\n' "${origin_url#git@github.com:}" "$ssh_alias"
        ;;
      https://github.com/*)
        printf 'git@github.com:%s\t%s\n' "${origin_url#https://github.com/}" "$ssh_alias"
        ;;
      ssh://git@github.com/*)
        printf 'git@github.com:%s\t%s\n' "${origin_url#ssh://git@github.com/}" "$ssh_alias"
        ;;
      git@*)
        # scp-style non-github.com host: probed only when a dotless host is a
        # GitHub alias (issue #71) — the same rule as the serial path.
        if [[ "$origin_url" =~ ^git@([a-zA-Z0-9._-]+):(.*)$ ]]; then
          host="${BASH_REMATCH[1]}"
          path="${BASH_REMATCH[2]}"
          if [[ "$host" != *.* && "$host" != "github.com" ]] && host_is_github_alias "$host"; then
            printf 'git@github.com:%s\t%s\n' "$path" "$ssh_alias"
          fi
        fi
        ;;
      ssh://git@*)
        if [[ "$origin_url" =~ ^ssh://git@([a-zA-Z0-9._-]+)/(.*)$ ]]; then
          host="${BASH_REMATCH[1]}"
          path="${BASH_REMATCH[2]}"
          if [[ "$host" != *.* && "$host" != "github.com" ]] && host_is_github_alias "$host"; then
            printf 'git@github.com:%s\t%s\n' "$path" "$ssh_alias"
          fi
        fi
        ;;
    esac
  done <<< "$repos"
  return 0
}

# One drain worker: run the CACHED probe for a single request and record the
# verdict (rc, url, expanded key) in $3 for the parent to collect. A request
# whose account key does not exist records "skip" so no verdict is cached
# for an empty key.
gas_probe_worker() {
  local url="$1" alias="$2" out="$3" rc=0 key expanded_key
  ssh_key_path_for_alias_set "$alias"
  key="$SSH_KEY_PATH_RESULT"
  expanded_key=$(expand_path "$key")
  if [[ -z "$key" || ! -f "$expanded_key" ]]; then
    printf 'skip\n' > "$out"
    return 0
  fi
  probe_remote_access "$url" "$alias" || rc=$?
  {
    printf '%s\n' "$rc"
    printf '%s\n' "$url"
    printf '%s\n' "$expanded_key"
  } > "$out"
  return 0
}

# Collect one worker result file into the per-run memo and the persistent
# cache. Missing, corrupt or skip files are ignored.
gas_probe_collect_one() {
  local rc_file="$1"
  [[ -f "$rc_file" ]] || return 0
  local rc recorded_url recorded_key
  {
    IFS= read -r rc
    IFS= read -r recorded_url
    IFS= read -r recorded_key
  } < "$rc_file" || return 0
  case "$rc" in ''|*[!0-9]*) return 0 ;; esac
  [[ -n "$recorded_url" ]] || return 0
  gas_probe_memo_put "$recorded_url|$recorded_key" "$rc"
  gas_probe_cache_write "$recorded_url" "$recorded_key" "$rc"
  return 0
}

# Run the probe requests in bounded parallel batches (issue #116). $1 is a
# file with one "probe_url<TAB>alias" request per line (see
# gas_probe_requests_for_repos). Each batch runs at most GAS_PROBE_PARALLEL
# probes (default 4) as background subshells — Bash 3.2 has no `wait -n`, so
# batches are joined with a plain `wait` — and the collected verdicts land in
# the per-run memo and the persistent cache, so the serial rewrite loop that
# follows spawns no probes of its own. N requests therefore cost
# ceil(N/cap) probe rounds instead of N sequential ones.
gas_probe_drain() {
  local requests_file="$1"
  [[ -s "$requests_file" ]] || return 0
  [[ "${GAS_REMOTE_ACCESS_CHECK:-true}" == "false" ]] && return 0
  local ttl
  ttl="${GAS_PROBE_CACHE_TTL:-300}"
  case "$ttl" in ''|*[!0-9]*) ttl=300 ;; esac
  (( ttl > 0 )) || return 0
  gas_alias_tables_build

  local cap="${GAS_PROBE_PARALLEL:-4}"
  case "$cap" in
    ''|*[!0-9]*) cap=4 ;;
  esac
  if (( cap < 1 )); then
    cap=1
  fi

  # Pin github.com's host key once, serially, so concurrent workers never
  # race the known_hosts write (each worker re-checks and then skips).
  local known_hosts_file="${GAS_SSH_KNOWN_HOSTS:-$HOME/.ssh/known_hosts}"
  if ! grep -q "^github.com " "$known_hosts_file" 2>/dev/null; then
    ensure_github_known_hosts >/dev/null 2>&1 || true
  fi

  local run_tmp
  run_tmp=$(mktemp -d "${TMPDIR:-/tmp}/gas-probe.XXXXXX") || return 0

  local i=0 collected=0 url alias
  while IFS=$'\t' read -r url alias; do
    [[ -n "$url" ]] || continue
    i=$((i + 1))
    # </dev/null: the worker must never consume the parent's requests-file
    # stdin (the read loop above is iterating over it).
    gas_probe_worker "$url" "$alias" "$run_tmp/$i.rc" < /dev/null &
    if (( i % cap == 0 )); then
      wait
      while (( collected < i )); do
        collected=$((collected + 1))
        gas_probe_collect_one "$run_tmp/$collected.rc"
      done
    fi
  done < "$requests_file"
  wait
  while (( collected < i )); do
    collected=$((collected + 1))
    gas_probe_collect_one "$run_tmp/$collected.rc"
  done
  rm -rf "$run_tmp"
  return 0
}

# Pre-compute the probe verdicts for a repo list (issue #116); no-op when
# the access check is disabled, the verdict cache is disabled, or the list
# is empty. Called by rewrite_workspace_remotes (apply) and cmd_audit --fix
# before their serial per-repo loops.
gas_prime_probe_verdicts() {
  local repos="$1" ssh_alias="$2"
  [[ -n "$repos" ]] || return 0
  [[ "${GAS_REMOTE_ACCESS_CHECK:-true}" == "false" ]] && return 0
  local ttl
  ttl="${GAS_PROBE_CACHE_TTL:-300}"
  case "$ttl" in ''|*[!0-9]*) ttl=300 ;; esac
  (( ttl > 0 )) || return 0
  gas_probe_cache_prune "$ttl"
  local requests_file
  requests_file=$(mktemp "${TMPDIR:-/tmp}/gas-probe-requests.XXXXXX") || return 0
  gas_probe_requests_for_repos "$repos" "$ssh_alias" > "$requests_file"
  gas_probe_drain "$requests_file"
  rm -f "$requests_file"
  return 0
}

# Perform `git remote set-url origin $1` after the access probe (issue #74).
# The probe runs against the resolvable github.com form of the target URL.
# Probe outcome 1 (access denied) leaves the remote unchanged and sets
# GAS_REWRITE_RESULT=broken; outcome 2 (cannot verify) warns and proceeds.
# Returns 0 when the URL was set, 1 when it was left unchanged.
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
  git remote set-url origin "$new_url"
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
# probe reports "rewritten", a refused probe leaves whatever
# set_origin_url_checked set ("broken" on probe outcome 1).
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
  if set_origin_url_checked "$new_url" "$ssh_alias"; then
    log_info "$GAS_CLASSIFY_OK_VERB in $repo_path"
    log_info "  Old: $origin_url"
    log_info "  New: $new_url"
    GAS_REWRITE_RESULT="rewritten"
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
# that is not deliberately configured as a non-GitHub host in ~/.ssh/config,
# or nothing if the URL is fine / non-github. Used by audit (issue #71).
unknown_alias_in_remote() {
  local origin_url="$1"
  local known_aliases="$2"  # newline-separated list of configured aliases

  if [[ "$origin_url" =~ ^git@([a-zA-Z0-9._-]+): ]]; then
    local host="${BASH_REMATCH[1]}"
    if [[ "$host" != *.* && "$host" != "github.com" ]]; then
      # Check if this alias is in the known list (fork-free, issue #121)
      if ! gas_alias_list_contains "$known_aliases" "$host"; then
        # A Host that ~/.ssh/config explicitly maps to a non-GitHub
        # HostName is deliberately not GitHub (issue #71 criterion 4) —
        # not a stale gas alias, so do not report it.
        ssh_config_hostname_for_set "$host"
        local mapped="$SSH_CONFIG_HOSTNAME_RESULT"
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
      if ! gas_alias_list_contains "$known_aliases" "$host"; then
        ssh_config_hostname_for_set "$host"
        local mapped="$SSH_CONFIG_HOSTNAME_RESULT"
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
      rewritten) ((rewritten++)) || true ;;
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
