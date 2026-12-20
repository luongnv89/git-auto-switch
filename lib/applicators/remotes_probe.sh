#!/usr/bin/env bash
# Remote access probing with the verdict cache and bounded drain (issue #175
# split from lib/applicators/remotes.sh, F-CLEAN-004). Sourced by remotes.sh.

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
# list $1 that the serial rewrite path would probe for alias $2. The URL-shape
# classification is classify_remote_url's — the same helper the serial path
# runs (issue #115, F-CLEAN-001) — so the two can never drift: a request is
# emitted exactly when the classification is "rewrite", with the probe URL in
# the resolvable git@github.com:<path> form set_origin_url_checked probes. A
# missing request still falls back to a serial probe (correct, just slow).
gas_probe_requests_for_repos() {
  local repos="$1" ssh_alias="$2"
  local repo origin_url
  while IFS= read -r repo; do
    [[ -n "$repo" ]] || continue
    repo_is_excluded "$repo" && continue
    origin_url=$(git -C "$repo" remote get-url origin 2>/dev/null) || continue
    [[ -n "$origin_url" ]] || continue
    # Already on the target alias — the serial path rewrites nothing.
    [[ "$origin_url" == "git@$ssh_alias:"* || "$origin_url" == "ssh://git@$ssh_alias/"* ]] && continue
    classify_remote_url "$origin_url" "$ssh_alias"
    [[ "$GAS_CLASSIFY_KIND" == "rewrite" ]] || continue
    printf 'git@github.com:%s\t%s\n' "${GAS_CLASSIFY_NEW_URL#git@*:}" "$ssh_alias"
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
