#!/usr/bin/env bats

load test_helper

setup_git_repo_with_remote() {
  local repo_path="$1"
  local remote_url="$2"

  mkdir -p "$repo_path"
  cd "$repo_path"
  git init -q
  git config user.name "Test User"
  git config user.email "test@example.com"
  git remote add origin "$remote_url"
}

@test "rewrite_repo_remotes converts github.com to SSH alias" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo.git"

  cd "$HOME/workspace/personal/repo1"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
}

@test "rewrite_repo_remotes converts HTTPS to SSH" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "https://github.com/user/repo.git"

  cd "$HOME/workspace/personal/repo1"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
}

@test "rewrite_repo_remotes handles URL without .git suffix" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo"

  cd "$HOME/workspace/personal/repo1"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gh-personal:user/repo" ]
}

@test "rewrite_repo_remotes converts ssh:// remote to SSH alias" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "ssh://git@github.com/user/repo.git"

  cd "$HOME/workspace/personal/repo1"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
}

@test "rewrite_repo_remotes skips ssh:// non-github remotes" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "ssh://git@gitlab.com/user/repo.git"

  cd "$HOME/workspace/personal/repo1"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  local new_url
  new_url=$(git remote get-url origin)
  # Should remain unchanged
  [ "$new_url" = "ssh://git@gitlab.com/user/repo.git" ]
}

@test "rewrite_repo_remotes skips non-github remotes" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@gitlab.com:user/repo.git"

  cd "$HOME/workspace/personal/repo1"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  local new_url
  new_url=$(git remote get-url origin)
  # Should remain unchanged
  [ "$new_url" = "git@gitlab.com:user/repo.git" ]
}

@test "rewrite_all_remotes processes multiple workspaces" {
  init_state
  add_account "$(account_json \
    --arg id "dev" --arg name "Developer" --arg ssh_alias "gh-dev" \
    --arg ssh_key_path "$HOME/.ssh/id_dev" \
    --argjson workspaces '["'"$HOME"'/workspace/a", "'"$HOME"'/workspace/b"]' \
    --arg git_name "Dev User" --arg git_email "dev@example.com")"
  save_state

  setup_git_repo_with_remote "$HOME/workspace/a/repo1" "git@github.com:user/repo1.git"
  setup_git_repo_with_remote "$HOME/workspace/b/repo2" "git@github.com:user/repo2.git"

  rewrite_all_remotes

  cd "$HOME/workspace/a/repo1"
  local url1
  url1=$(git remote get-url origin)
  [ "$url1" = "git@gh-dev:user/repo1.git" ]

  cd "$HOME/workspace/b/repo2"
  local url2
  url2=$(git remote get-url origin)
  [ "$url2" = "git@gh-dev:user/repo2.git" ]
}

@test "find_git_repos walks a workspace only once while the cache is fresh (F-PERF-002)" {
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  setup_git_repo_with_remote "$ws/repo2" "git@github.com:user/repo2.git"
  cd "$HOME"

  PATH="$STUB_BIN:$PATH" find_git_repos "$ws"
  PATH="$STUB_BIN:$PATH" find_git_repos "$ws"

  [ "$(find_call_count)" -eq 1 ]
}

@test "find_git_repos returns the same repository list from cache" {
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  setup_git_repo_with_remote "$ws/repo2" "git@github.com:user/repo2.git"
  cd "$HOME"

  local first second
  first=$(PATH="$STUB_BIN:$PATH" find_git_repos "$ws")
  second=$(PATH="$STUB_BIN:$PATH" find_git_repos "$ws")

  [ "$first" = "$second" ]
  echo "$second" | grep -q "repo1"
  echo "$second" | grep -q "repo2"
  [ "$(find_call_count)" -eq 1 ]
}

@test "find_git_repos shares one walk between rewrite_workspace_remotes and a repeat scan" {
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  cd "$HOME"

  PATH="$STUB_BIN:$PATH" rewrite_workspace_remotes "$ws" "gh-personal"
  PATH="$STUB_BIN:$PATH" find_git_repos "$ws"

  [ "$(find_call_count)" -eq 1 ]
}

@test "find_git_repos rescans when GAS_SCAN_CACHE_TTL=0 disables the cache" {
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  cd "$HOME"

  GAS_SCAN_CACHE_TTL=0 PATH="$STUB_BIN:$PATH" find_git_repos "$ws"
  GAS_SCAN_CACHE_TTL=0 PATH="$STUB_BIN:$PATH" find_git_repos "$ws"

  [ "$(find_call_count)" -eq 2 ]
}

@test "find_git_repos rescans after the cache TTL expires" {
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  cd "$HOME"

  PATH="$STUB_BIN:$PATH" find_git_repos "$ws"
  [ "$(find_call_count)" -eq 1 ]

  # Age the cache entry past the TTL by rewriting its header epoch.
  local cache_dir="$HOME/.git-auto-switch/cache/repo-scans"
  local entry
  entry=$(ls "$cache_dir" | head -n 1)
  {
    echo "# gas-repo-scan v1 1000000000"
    tail -n +2 "$cache_dir/$entry"
  } > "$cache_dir/$entry.aged"
  mv "$cache_dir/$entry.aged" "$cache_dir/$entry"

  PATH="$STUB_BIN:$PATH" find_git_repos "$ws"
  [ "$(find_call_count)" -eq 2 ]
}

@test "find_git_repos caches an empty workspace scan" {
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  mkdir -p "$ws"
  cd "$HOME"

  local first second
  first=$(PATH="$STUB_BIN:$PATH" find_git_repos "$ws")
  second=$(PATH="$STUB_BIN:$PATH" find_git_repos "$ws")

  [ -z "$first" ]
  [ -z "$second" ]
  [ "$(find_call_count)" -eq 1 ]
}

@test "find_git_repos ignores a cache entry written for another workspace" {
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  local other="$HOME/workspace/other"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  setup_git_repo_with_remote "$other/repo2" "git@github.com:user/repo2.git"
  cd "$HOME"

  # Forge a cache file for $ws whose recorded dir is $other (collision guard).
  local cache_dir="$HOME/.git-auto-switch/cache/repo-scans"
  mkdir -p "$cache_dir"
  local key
  key=$(printf '%s' "$ws" | cksum | tr ' ' '-')
  {
    printf '# gas-repo-scan v1 %s\n' "$(date +%s)"
    printf '%s\n' "$other"
    printf '%s\n' "$other/repo2"
  } > "$cache_dir/scan-$key"

  local repos
  repos=$(PATH="$STUB_BIN:$PATH" find_git_repos "$ws")

  [ "$(find_call_count)" -eq 1 ]
  echo "$repos" | grep -q "personal/repo1"
  run grep -q "other/repo2" <<< "$repos"
  [ "$status" -ne 0 ]
}

# --- Issues #119/#125: pruned walk, no dirname fork, cache/backup retention ---

@test "find_git_repos prunes the walk and forks no dirname per repo (issue #119)" {
  create_test_state
  save_state
  setup_find_stub

  # A dirname stub logs every fork; the scan path must not call it at all.
  local real_dirname
  real_dirname="$(command -v dirname)"
  cat > "$STUB_BIN/dirname" <<EOF
#!/usr/bin/env bash
echo "dirname \$*" >> "$TEST_TEMP_DIR/dirname-calls.log"
exec "$real_dirname" "\$@"
EOF
  chmod +x "$STUB_BIN/dirname"

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  setup_git_repo_with_remote "$ws/repo2" "git@github.com:user/repo2.git"
  setup_git_repo_with_remote "$ws/repo3" "git@github.com:user/repo3.git"
  cd "$HOME"

  PATH="$STUB_BIN:$PATH" find_git_repos "$ws" >/dev/null

  grep -q -- "-prune" "$FIND_CALLS_LOG"
  [ ! -f "$TEST_TEMP_DIR/dirname-calls.log" ]
}

@test "find_git_repos does not descend into a matched .git directory (issue #119)" {
  create_test_state
  save_state

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  # A nested .git inside repo1's own .git must never surface as a repo.
  mkdir -p "$ws/repo1/.git/nested/.git"
  cd "$HOME"

  local repos
  repos=$(GAS_SCAN_CACHE_TTL=0 find_git_repos "$ws")

  echo "$repos" | grep -q "personal/repo1"
  run grep -q "nested" <<< "$repos"
  [ "$status" -ne 0 ]
}

@test "find_git_repos evicts scan-cache files older than the TTL (issue #125)" {
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  cd "$HOME"

  local cache_dir="$HOME/.git-auto-switch/cache/repo-scans"
  mkdir -p "$cache_dir"
  local now i
  now=$(date +%s)
  for i in {1..20}; do
    printf '# gas-repo-scan v1 %s\n%s\n' "$((now - 100000))" "$HOME/old/ws$i" > "$cache_dir/scan-expired-$i"
  done
  for i in 1 2; do
    printf '# gas-repo-scan v1 %s\n%s\n' "$now" "$HOME/fresh/ws$i" > "$cache_dir/scan-fresh-$i"
  done

  PATH="$STUB_BIN:$PATH" find_git_repos "$ws" >/dev/null

  [ "$(ls "$cache_dir" | grep -c '^scan-expired-')" -eq 0 ]
  [ "$(ls "$cache_dir" | grep -c '^scan-fresh-')" -eq 2 ]
}

@test "find_git_repos leaves unparseable scan-cache files untouched (issue #125)" {
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  cd "$HOME"

  local cache_dir="$HOME/.git-auto-switch/cache/repo-scans"
  mkdir -p "$cache_dir"
  echo "not a gas scan file" > "$cache_dir/scan-corrupt"
  echo "keep me" > "$cache_dir/notes.txt"

  PATH="$STUB_BIN:$PATH" find_git_repos "$ws" >/dev/null

  [ -f "$cache_dir/scan-corrupt" ]
  [ -f "$cache_dir/notes.txt" ]
}

# --- F-BUG-007 (issue #103): degraded workspace scans ---

@test "find_git_repos tolerates an unreadable subdirectory under errexit (F-BUG-007, issue #103)" {
  [ "$(id -u)" -ne 0 ] || skip "chmod 000 cannot block reads when running as root"

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  mkdir -p "$ws/nested/locked"
  chmod 000 "$ws/nested/locked"
  cd "$HOME"

  # Direct call in a nested shell carrying the entry scripts' set -euo
  # pipefail (gas:9) — the context where an unguarded failed assignment
  # aborts the run mid-apply. run captures the status either way.
  run bash -c '
    set -euo pipefail
    source "$1/lib/core/constants.sh"
    source "$1/lib/core/logger.sh"
    source "$1/lib/core/utils.sh"
    source "$1/lib/applicators/remotes.sh"
    find_git_repos "$2"
  ' _ "$PROJECT_ROOT" "$ws"
  chmod 755 "$ws/nested/locked" # restore so teardown can remove the fixture

  [ "$status" -eq 0 ]
  [[ "$output" == *"$ws/repo1"* ]]
  [[ "$output" == *"Permission denied"* ]]
}

@test "find_git_repos does not cache a degraded walk (F-BUG-007, issue #103)" {
  [ "$(id -u)" -ne 0 ] || skip "chmod 000 cannot block reads when running as root"
  create_test_state
  save_state
  setup_find_stub

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  mkdir -p "$ws/locked"
  chmod 000 "$ws/locked"
  cd "$HOME"

  # A partial list must never be served from the scan cache: both calls
  # re-walk, and each still lists the readable repository.
  local first second
  first=$(PATH="$STUB_BIN:$PATH" find_git_repos "$ws" 2>/dev/null)
  second=$(PATH="$STUB_BIN:$PATH" find_git_repos "$ws" 2>/dev/null)
  chmod 755 "$ws/locked" # restore so teardown can remove the fixture

  [ "$(find_call_count)" -eq 2 ]
  [[ "$first" == *"$ws/repo1"* ]]
  [[ "$second" == *"$ws/repo1"* ]]
}

@test "rewrite_workspace_remotes surfaces a degraded scan without aborting (F-BUG-007, issue #103)" {
  [ "$(id -u)" -ne 0 ] || skip "chmod 000 cannot block reads when running as root"
  create_test_state
  save_state

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo1" "git@github.com:user/repo1.git"
  mkdir -p "$ws/locked"
  chmod 000 "$ws/locked"
  cd "$HOME"

  run rewrite_workspace_remotes "$ws" "gh-personal"
  chmod 755 "$ws/locked" # restore so teardown can remove the fixture

  [ "$status" -eq 0 ]
  [[ "$output" == *"Permission denied"* ]]
  [ "$(git -C "$ws/repo1" remote get-url origin)" = "git@gh-personal:user/repo1.git" ]
}

# --- Issue #71: stale alias detection ---

@test "rewrite_repo_remotes rewrites stale bare-alias remote to current alias (issue #71)" {
  create_test_state
  save_state

  # gh-old is no longer in config.json, but ~/.ssh/config still maps it to
  # github.com, so it is a GitHub alias and may be rewritten.
  cat > "$SSH_CONFIG" <<'EOF'
Host gh-old
  HostName github.com
  User git
EOF

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@gh-old:owner/repo.git"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  cd "$HOME/workspace/personal/repo1"
  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gh-personal:owner/repo.git" ]
  [ "$GAS_REWRITE_RESULT" = "rewritten" ]
}

@test "rewrite_repo_remotes rewrites stale ssh:// bare-alias remote (issue #71)" {
  create_test_state
  save_state

  cat > "$SSH_CONFIG" <<'EOF'
Host gh-old
  HostName github.com
  User git
EOF

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "ssh://git@gh-old/owner/repo.git"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  cd "$HOME/workspace/personal/repo1"
  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gh-personal:owner/repo.git" ]
}

@test "rewrite_repo_remotes never rewrites a dotless non-GitHub host (issue #71 criterion 4)" {
  create_test_state
  save_state

  # git@gitlab: is dotless but is NOT a gas alias and ~/.ssh/config maps it to
  # a non-GitHub HostName — it must be left unchanged.
  cat > "$SSH_CONFIG" <<'EOF'
Host gitlab
  HostName gitlab.example.com
  User git
EOF

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@gitlab:org/repo.git"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  cd "$HOME/workspace/personal/repo1"
  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gitlab:org/repo.git" ]
  [ "$GAS_REWRITE_RESULT" = "skipped" ]
}

@test "rewrite_repo_remotes leaves a fully removed (unmapped) dotless alias unchanged (issue #107)" {
  create_test_state
  save_state

  # gh-old is gone from config.json AND has no ~/.ssh/config entry. Issue #107
  # reclassifies the #71 AC71-2 stale-alias heuristic as a bug (F-BUG-011): an
  # unmapped dotless host may be an internal host resolved via internal
  # DNS/search domains, so it is left unchanged.
  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@gh-old:owner/repo.git"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  cd "$HOME/workspace/personal/repo1"
  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gh-old:owner/repo.git" ]
  [ "$GAS_REWRITE_RESULT" = "skipped" ]
}

@test "rewrite_repo_remotes leaves an internal git@git: host untouched while rewriting a github.com-mapped alias (issue #107 AC1)" {
  create_test_state
  save_state

  # Internal host: dotless, not a configured gas alias, no ~/.ssh/config
  # entry — resolved via internal DNS/search domains, never rewritten.
  setup_git_repo_with_remote "$HOME/workspace/personal/internal" "git@git:org/repo.git"
  # GitHub alias: ~/.ssh/config maps gh-old to github.com — still rewritten.
  cat > "$SSH_CONFIG" <<'EOF'
Host gh-old
  HostName github.com
  User git
EOF
  setup_git_repo_with_remote "$HOME/workspace/personal/aliased" "git@gh-old:owner/repo.git"

  rewrite_repo_remotes "$HOME/workspace/personal/internal" "gh-personal"
  rewrite_repo_remotes "$HOME/workspace/personal/aliased" "gh-personal"

  [ "$(git -C "$HOME/workspace/personal/internal" remote get-url origin)" = "git@git:org/repo.git" ]
  [ "$(git -C "$HOME/workspace/personal/aliased" remote get-url origin)" = "git@gh-personal:owner/repo.git" ]
}

@test "rewrite_repo_remotes rewrites a configured gas alias host (issue #71)" {
  create_test_state
  save_state

  # gh-personal is a configured alias in config.json — a remote already on
  # another configured alias (none here) ... use a second configured alias.
  init_state
  add_account "$(account_json \
    --arg id "personal" --arg name "Personal" --arg ssh_alias "gh-personal" \
    --arg ssh_key_path "$HOME/.ssh/id_personal" \
    --argjson workspaces '["'"$HOME"'/workspace/personal"]' \
    --arg git_name "John Doe" --arg git_email "john@personal.com")"
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@gh-work:owner/repo.git"
  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"
  cd "$HOME/workspace/personal/repo1"
  [ "$(git remote get-url origin)" = "git@gh-personal:owner/repo.git" ]
}

@test "rewrite_repo_remotes leaves real-hostname remotes alone (issue #71)" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@gitlab.com:user/repo.git"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  cd "$HOME/workspace/personal/repo1"
  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gitlab.com:user/repo.git" ]
  [ "$GAS_REWRITE_RESULT" = "skipped" ]
}

# --- Issue #171: the dispatch's catch-all skip arm (skip_other URL shapes) ---

@test "rewrite_repo_remotes leaves an unrecognized URL shape unchanged and reports skipped (issue #171)" {
  create_test_state
  save_state

  # https on a non-GitHub host matches no recognized shape, so
  # classify_remote_url leaves GAS_CLASSIFY_KIND at "skip_other" and the
  # dispatch's catch-all *) arm must leave the remote unchanged and report
  # the skipped result (issue #171 AC1).
  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "https://gitlab.com/user/repo.git"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  cd "$HOME/workspace/personal/repo1"
  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "https://gitlab.com/user/repo.git" ]
  [ "$GAS_REWRITE_RESULT" = "skipped" ]
}

@test "unknown_alias_in_remote ignores an unmapped dotless host that apply leaves unchanged (issue #169)" {
  # No ~/.ssh/config entry and no known-alias state, so host_is_github_alias
  # returns 1 and gas apply leaves the remote unchanged; audit must not flag
  # it as an unknown alias either (issue #169 AC1). Replaces the issue #71
  # expectation that reported any unconfigured dotless host — that behavior
  # is removed by issue #169's acceptance criterion.
  run unknown_alias_in_remote "git@gh-old:owner/repo.git" "gh-personal"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "unknown_alias_in_remote ignores an unmapped dotless host in ssh:// remotes (issue #169)" {
  run unknown_alias_in_remote "ssh://git@git/org/repo.git" "gh-personal"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "unknown_alias_in_remote and host_is_github_alias agree on the same host (issue #169)" {
  # AC1 alignment: audit reports a dotless host exactly when apply's own
  # predicate (host_is_github_alias) accepts it and it is not configured.
  cat > "$SSH_CONFIG" <<'SSHEOF'
Host gh-old
  HostName github.com
SSHEOF
  run host_is_github_alias "gh-old"
  [ "$status" -eq 0 ]
  local result
  result=$(unknown_alias_in_remote "git@gh-old:owner/repo.git" "gh-personal")
  [ "$result" = "gh-old" ]

  run host_is_github_alias "git"
  [ "$status" -eq 1 ]
  run unknown_alias_in_remote "git@git:org/repo.git" "gh-personal"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "unknown_alias_in_remote ignores URLs with no scp-style or ssh:// host (issue #169)" {
  # T1 both sides of the new -z "$host" guard: a URL matching neither regex
  # has no host to report.
  run unknown_alias_in_remote "https://gitlab.com/org/repo.git" "gh-personal"
  [ "$status" -eq 1 ]
  [ -z "$output" ]
}

@test "unknown_alias_in_remote ignores known alias (issue #71)" {
  run unknown_alias_in_remote "git@gh-personal:owner/repo.git" "gh-personal"
  [ "$status" -eq 1 ]
}

@test "unknown_alias_in_remote ignores github.com (issue #71)" {
  run unknown_alias_in_remote "git@github.com:owner/repo.git" "gh-personal"
  [ "$status" -eq 1 ]
}

@test "unknown_alias_in_remote ignores real hostnames (issue #71)" {
  run unknown_alias_in_remote "git@gitlab.com:owner/repo.git" "gh-personal"
  [ "$status" -eq 1 ]
}

@test "rewrite_workspace_remotes reports rewritten/skipped counts (issue #71)" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo1.git"
  setup_git_repo_with_remote "$HOME/workspace/personal/repo2" "git@gitlab.com:user/repo2.git"

  GAS_SCAN_CACHE_TTL=0 run rewrite_workspace_remotes "$HOME/workspace/personal" "gh-personal"
  [ "$status" -eq 0 ]
  [[ "$output" == *"rewritten: 1"* ]]
  [[ "$output" == *"skipped: 1"* ]]
}

# --- Issue #74: .gas-exclude and dry-run ---

@test "rewrite_repo_remotes skips repo with .gas-exclude (issue #74)" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo.git"
  touch "$HOME/workspace/personal/repo1/.gas-exclude"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  cd "$HOME/workspace/personal/repo1"
  local new_url
  new_url=$(git remote get-url origin)
  # Should remain unchanged
  [ "$new_url" = "git@github.com:user/repo.git" ]
  [ "$GAS_REWRITE_RESULT" = "skipped" ]
}

@test "rewrite_repo_remotes dry-run does not change remote (issue #74)" {
  create_test_state
  save_state

  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo.git"

  # Issue #110: dry-run comes from the GAS_DRY_RUN named global.
  GAS_DRY_RUN=true rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"

  cd "$HOME/workspace/personal/repo1"
  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@github.com:user/repo.git" ]
  [ "$GAS_REWRITE_RESULT" = "rewritten" ]
}

@test "repo_is_excluded returns true when .gas-exclude exists (issue #74)" {
  local dir="$TEST_TEMP_DIR/somerepo"
  mkdir -p "$dir"
  touch "$dir/.gas-exclude"
  repo_is_excluded "$dir"
  [ $? -eq 0 ]
}

@test "repo_is_excluded returns false when no .gas-exclude (issue #74)" {
  local dir="$TEST_TEMP_DIR/somerepo"
  mkdir -p "$dir"
  run repo_is_excluded "$dir"
  [ "$status" -ne 0 ]
}

# --- Issue #71 criterion 4 / R5: audit must not flag deliberately non-GitHub hosts ---

@test "unknown_alias_in_remote ignores a host ssh config maps to a non-GitHub HostName (issue #71)" {
  cat > "$SSH_CONFIG" <<'SSHEOF'
Host gitlab
  HostName gitlab.example.com
SSHEOF
  run unknown_alias_in_remote "git@gitlab:org/repo.git" "gh-personal"
  [ "$status" -eq 1 ]
}

@test "unknown_alias_in_remote still reports a GitHub-mapped but unconfigured alias (issue #71)" {
  cat > "$SSH_CONFIG" <<'SSHEOF'
Host gh-old
  HostName github.com
SSHEOF
  local result
  result=$(unknown_alias_in_remote "git@gh-old:owner/repo.git" "gh-personal")
  [ "$result" = "gh-old" ]
}

# --- Issue #74 / R6: access probe before rewriting a remote ---

# setup_git_ls_remote_stub / setup_git_ls_remote_sleep_stub / seed_known_hosts
# / ls_remote_call_count live in test_helper.bash (shared with audit.bats).

@test "rewrite_repo_remotes probes access with the account key before set-url (issue #74)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub
  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo.git"

  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_LS_REMOTE_RC=0 PATH="$GIT_STUB_BIN:$PATH" \
    rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"
  [ "$GAS_REWRITE_RESULT" = "rewritten" ]

  cd "$HOME/workspace/personal/repo1"
  [ "$(git remote get-url origin)" = "git@gh-personal:user/repo.git" ]

  # The probe ran ls-remote against the RESOLVABLE github.com form of the new
  # URL, with the account key pinned and strict host-key checking (never
  # accept-new).
  grep -q "url=git@github.com:user/repo.git" "$GIT_STUB_LOG"
  grep -q -- "-F /dev/null" "$GIT_STUB_LOG"
  # The key path is quoted as one shell word (issue #98)
  grep -q -- "-i '$HOME/.ssh/id_personal'" "$GIT_STUB_LOG"
  grep -q -- "-o IdentitiesOnly=yes" "$GIT_STUB_LOG"
  grep -q -- "-o StrictHostKeyChecking=yes" "$GIT_STUB_LOG"
  run grep -q -- "accept-new" "$GIT_STUB_LOG"
  [ "$status" -ne 0 ]
}

@test "rewrite_repo_remotes reports broken and leaves the remote unchanged when access is denied (issue #74)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub
  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo.git"

  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_LS_REMOTE_RC=128 \
    GIT_STUB_LS_REMOTE_ERR="remote: Repository not found.
fatal: Could not read from remote repository." \
    PATH="$GIT_STUB_BIN:$PATH" \
    rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal" > "$TEST_TEMP_DIR/probe.log" 2>&1
  [ "$GAS_REWRITE_RESULT" = "broken" ]

  cd "$HOME/workspace/personal/repo1"
  [ "$(git remote get-url origin)" = "git@github.com:user/repo.git" ]
  # The warning names the repo and the account
  grep -q "gh-personal" "$TEST_TEMP_DIR/probe.log"
  grep -q "repo1" "$TEST_TEMP_DIR/probe.log"
  grep -qi "no access" "$TEST_TEMP_DIR/probe.log"
}

@test "rewrite_repo_remotes proceeds with the rewrite when the probe cannot verify access (issue #74, offline/fake key)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub
  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo.git"

  # Key not registered with GitHub at all (offline harness / fake key):
  # 'Permission denied (publickey)' => cannot verify => warn + rewrite.
  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_LS_REMOTE_RC=255 \
    GIT_STUB_LS_REMOTE_ERR="git@github.com: Permission denied (publickey)." \
    PATH="$GIT_STUB_BIN:$PATH" \
    rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal" > "$TEST_TEMP_DIR/probe2.log" 2>&1
  [ "$GAS_REWRITE_RESULT" = "rewritten" ]

  cd "$HOME/workspace/personal/repo1"
  [ "$(git remote get-url origin)" = "git@gh-personal:user/repo.git" ]
  grep -qi "could not verify" "$TEST_TEMP_DIR/probe2.log"
}

@test "rewrite_repo_remotes proceeds with the rewrite on network errors (issue #74, offline gate)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub
  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo.git"

  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_LS_REMOTE_RC=255 \
    GIT_STUB_LS_REMOTE_ERR="ssh: Could not resolve hostname github.com: Name or service not known" \
    PATH="$GIT_STUB_BIN:$PATH" \
    rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal" > "$TEST_TEMP_DIR/probe3.log" 2>&1
  [ "$GAS_REWRITE_RESULT" = "rewritten" ]

  cd "$HOME/workspace/personal/repo1"
  [ "$(git remote get-url origin)" = "git@gh-personal:user/repo.git" ]
}

@test "rewrite_repo_remotes dry-run never probes or changes the remote (issue #74)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  setup_git_ls_remote_stub
  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@github.com:user/repo.git"

  GAS_DRY_RUN=true GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_LS_REMOTE_RC=128 PATH="$GIT_STUB_BIN:$PATH" \
    rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal"
  [ "$GAS_REWRITE_RESULT" = "rewritten" ]
  [ ! -s "$GIT_STUB_LOG" ]

  cd "$HOME/workspace/personal/repo1"
  [ "$(git remote get-url origin)" = "git@github.com:user/repo.git" ]
}

@test "rewrite_all_remotes with GAS_DRY_RUN=true previews the whole chain without changing remotes (issue #110)" {
  # Issue #110 AC1: the dry-run flag travels as the GAS_DRY_RUN named global
  # through rewrite_all_remotes -> rewrite_workspace_remotes ->
  # rewrite_repo_remotes -> apply_remote_rewrite, with no string param.
  init_state
  add_account "$(account_json \
    --arg id "dev" --arg name "Developer" --arg ssh_alias "gh-dev" \
    --arg ssh_key_path "$HOME/.ssh/id_dev" \
    --argjson workspaces '["'"$HOME"'/workspace/a"]' \
    --arg git_name "Dev User" --arg git_email "dev@example.com")"
  save_state

  setup_git_repo_with_remote "$HOME/workspace/a/repo1" "git@github.com:user/repo1.git"

  GAS_DRY_RUN=true run rewrite_all_remotes
  [ "$status" -eq 0 ]
  [[ "$output" == *"[dry-run] Previewing remote changes in workspace"* ]]
  [[ "$output" == *"[dry-run]"* ]]

  cd "$HOME/workspace/a/repo1"
  [ "$(git remote get-url origin)" = "git@github.com:user/repo1.git" ]
}

@test "rewrite_all_remotes with GAS_DRY_RUN=false applies for real (issue #110)" {
  # The other side of the GAS_DRY_RUN branch (T1): the default path still
  # rewrites, proving the global's default is a real apply.
  init_state
  add_account "$(account_json \
    --arg id "dev" --arg name "Developer" --arg ssh_alias "gh-dev" \
    --arg ssh_key_path "$HOME/.ssh/id_dev" \
    --argjson workspaces '["'"$HOME"'/workspace/a"]' \
    --arg git_name "Dev User" --arg git_email "dev@example.com")"
  save_state

  setup_git_repo_with_remote "$HOME/workspace/a/repo1" "git@github.com:user/repo1.git"

  run rewrite_all_remotes
  [ "$status" -eq 0 ]

  cd "$HOME/workspace/a/repo1"
  [ "$(git remote get-url origin)" = "git@gh-dev:user/repo1.git" ]
}

# --- Issue #98: key path quoted as one shell word in GIT_SSH_COMMAND -------

@test "probe_remote_access passes a spaced key path as a single quoted shell word" {
  init_state
  add_account "$(account_json \
    --arg id "personal" --arg name "Personal" --arg ssh_alias "gh-personal" \
    --arg ssh_key_path "$HOME/.ssh/my keys/id_rsa" \
    --argjson workspaces '["'"$HOME"'/workspace/personal"]' \
    --arg git_name "John Doe" --arg git_email "john@personal.com")"
  save_state
  mkdir -p "$HOME/.ssh/my keys"
  touch "$HOME/.ssh/my keys/id_rsa"
  seed_known_hosts
  setup_git_ls_remote_stub

  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_LS_REMOTE_RC=0 PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"

  # The constructed GIT_SSH_COMMAND keeps the spaced path one shell word
  grep -q -- "-i '$HOME/.ssh/my keys/id_rsa'" "$GIT_STUB_LOG"
  # ...and no unquoted variant that would word-split
  run grep -q -- "-i $HOME/.ssh/my keys/id_rsa" "$GIT_STUB_LOG"
  [ "$status" -ne 0 ]
}

@test "probe_remote_access refuses a key path with shell metacharacters" {
  init_state
  # Bypass add_account validation to prove the probe itself never builds a
  # command from a metacharacter-laden path.
  STATE_JSON=$(echo "$STATE_JSON" | jq --arg key '/tmp/key;reboot' \
    '.accounts = [{id: "evil", name: "Evil", ssh_alias: "gh-evil", ssh_key_path: $key, workspaces: ["/tmp/w"], git_name: "Evil", git_email: "e@e.com"}]')
  save_state
  mkdir -p /tmp
  touch "/tmp/key;reboot" 2>/dev/null || true

  run bash -c 'source "'"$PROJECT_ROOT"'/lib/core/constants.sh"; source "'"$PROJECT_ROOT"'/lib/core/logger.sh"; source "'"$PROJECT_ROOT"'/lib/core/utils.sh"; source "'"$PROJECT_ROOT"'/lib/state/state.sh"; source "'"$PROJECT_ROOT"'/lib/state/account.sh"; source "'"$PROJECT_ROOT"'/lib/applicators/remotes.sh"; load_state'
  [ "$status" -ne 0 ]
  [[ "$output" == *"Invalid SSH key path"* ]]
}

# --- Issues #116/#121: probe verdict cache, bounded parallel drain, memoized lookups ---

@test "probe_remote_access memoizes the verdict per (url,key) within a run (issue #116)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"
  GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"

  [ "$(ls_remote_call_count)" -eq 1 ]
}

@test "probe verdict cache persists beyond the per-run memo within the TTL (issue #116)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"
  [ "$(ls_remote_call_count)" -eq 1 ]

  # Simulate a fresh process: the per-run memo is gone, the persistent cache
  # under $CONFIG_DIR survives and answers without a new ls-remote.
  GAS_PROBE_MEMO=""
  GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"
  [ "$(ls_remote_call_count)" -eq 1 ]
}

@test "GAS_PROBE_CACHE_TTL=0 disables the verdict cache (issue #116)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  GAS_PROBE_CACHE_TTL=0 GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"
  GAS_PROBE_CACHE_TTL=0 GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"

  [ "$(ls_remote_call_count)" -eq 2 ]
}

@test "probe verdict cache entry older than the TTL triggers a fresh access probe (issue #152)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  # Prime the persistent cache with one stubbed probe.
  GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"
  [ "$(ls_remote_call_count)" -eq 1 ]

  # Age the cached verdict past the TTL by rewriting its header epoch (the
  # same technique as the repo-scan TTL test above).
  local cache_dir="$HOME/.git-auto-switch/cache/probe-verdicts"
  local entry
  entry=$(ls "$cache_dir" | head -n 1)
  {
    echo "# gas-probe-verdict v1 1000000000"
    tail -n +2 "$cache_dir/$entry"
  } > "$cache_dir/$entry.aged"
  mv "$cache_dir/$entry.aged" "$cache_dir/$entry"

  # Simulate a fresh process: the per-run memo is gone, so the persistent
  # cache is consulted — and must reject the expired entry, forcing a fresh
  # ls-remote probe.
  GAS_PROBE_MEMO=""
  GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"

  [ "$(ls_remote_call_count)" -eq 2 ]
}

@test "gas_prime_probe_verdicts evicts expired probe-verdict files on the next prime (issue #152)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  # Forge expired and fresh verdict entries directly in the cache directory.
  local cache_dir="$HOME/.git-auto-switch/cache/probe-verdicts"
  mkdir -p "$cache_dir"
  local now i
  now=$(date +%s)
  for i in 1 2 3; do
    printf '# gas-probe-verdict v1 %s\n0\ngit@github.com:user/expired%s.git\n%s\n' \
      "$((now - 100000))" "$i" "$HOME/.ssh/id_personal" > "$cache_dir/probe-expired-$i"
  done
  for i in 1 2; do
    printf '# gas-probe-verdict v1 %s\n0\ngit@github.com:user/fresh%s.git\n%s\n' \
      "$now" "$i" "$HOME/.ssh/id_personal" > "$cache_dir/probe-fresh-$i"
  done

  # The next prime prunes before it drains; a repo already on the target
  # alias emits no probe request, so the drain stays offline and empty.
  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@gh-personal:user/repo1.git"
  cd "$HOME"

  GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    gas_prime_probe_verdicts "$HOME/workspace/personal/repo1" "gh-personal"

  [ "$(ls "$cache_dir" | grep -c '^probe-expired-')" -eq 0 ]
  [ "$(ls "$cache_dir" | grep -c '^probe-fresh-')" -eq 2 ]
}

@test "rewrite_workspace_remotes drains probes in bounded parallel batches (issue #116)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_sleep_stub

  local ws="$HOME/workspace/personal" i
  for i in 1 2 3 4 5; do
    setup_git_repo_with_remote "$ws/repo$i" "git@github.com:user/repo$i.git"
  done
  cd "$HOME"

  # Five 2s probes would take ~10s serially; with the parallel cap they
  # overlap into one ~2s round. Each run executes in a fresh subshell, so
  # only the persistent verdict cache carries over between the two runs.
  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_SLEEP=2 GAS_PROBE_PARALLEL=5 \
    PATH="$GIT_STUB_BIN:$PATH" \
    run assert_completes_within 8 rewrite_workspace_remotes "$ws" "gh-personal"
  [ "$status" -eq 0 ]
  [ "$(ls_remote_call_count)" -eq 5 ]

  # Every repo was still rewritten through the serial loop.
  for i in 1 2 3 4 5; do
    [ "$(git -C "$ws/repo$i" remote get-url origin)" = "git@gh-personal:user/repo$i.git" ]
  done

  # Repeat run with the remotes reset: the persistent verdict cache answers
  # and no new probe spawns.
  for i in 1 2 3 4 5; do
    git -C "$ws/repo$i" remote set-url origin "git@github.com:user/repo$i.git"
  done
  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_SLEEP=2 GAS_PROBE_PARALLEL=5 \
    PATH="$GIT_STUB_BIN:$PATH" \
    run assert_completes_within 8 rewrite_workspace_remotes "$ws" "gh-personal"
  [ "$status" -eq 0 ]
  [ "$(ls_remote_call_count)" -eq 5 ]
}

@test "drained probe verdicts preserve per-repo rewrite semantics (issue #116)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_sleep_stub

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo-good" "git@github.com:user/repo-good.git"
  setup_git_repo_with_remote "$ws/repo-bad" "git@github.com:user/repo-bad.git"
  cd "$HOME"

  # The stub denies only repo-bad; each repo must get its OWN verdict.
  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_FAIL_URL="repo-bad" GAS_PROBE_PARALLEL=2 \
    PATH="$GIT_STUB_BIN:$PATH" \
    rewrite_workspace_remotes "$ws" "gh-personal" > "$TEST_TEMP_DIR/drain.log" 2>&1

  [ "$(git -C "$ws/repo-good" remote get-url origin)" = "git@gh-personal:user/repo-good.git" ]
  [ "$(git -C "$ws/repo-bad" remote get-url origin)" = "git@github.com:user/repo-bad.git" ]
  [ "$(ls_remote_call_count)" -eq 2 ]
  grep -q "rewritten: 1" "$TEST_TEMP_DIR/drain.log"
  grep -q "broken: 1" "$TEST_TEMP_DIR/drain.log"
}

@test "a remote that git cannot write is counted as broken, not rewritten (issue #242)" {
  create_test_state
  save_state
  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo-ok" "git@github.com:user/repo-ok.git"
  setup_git_repo_with_remote "$ws/repo-locked" "git@github.com:user/repo-locked.git"
  touch "$ws/repo-locked/.git/config.lock"
  cd "$HOME"

  run rewrite_workspace_remotes "$ws" "gh-personal"
  [ "$status" -eq 0 ]
  [ "$(git -C "$ws/repo-ok" remote get-url origin)" = "git@gh-personal:user/repo-ok.git" ]
  [ "$(git -C "$ws/repo-locked" remote get-url origin)" = "git@github.com:user/repo-locked.git" ]
  [[ "$output" == *"Rewrote remote in $ws/repo-ok"* ]]
  [[ "$output" != *"Rewrote remote in $ws/repo-locked"* ]]
  [[ "$output" == *"rewritten: 1, skipped: 0, broken: 1"* ]]

  # Git's own error stays visible, and the warning does not blame the access.
  [[ "$output" == *".git/config"*"Git could not change the remote in $ws/repo-locked"* ]]
  [[ "$output" != *"has no access"* ]]
}

@test "GAS_REMOTE_ACCESS_CHECK=false skips the probe drain entirely (issue #116)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  local ws="$HOME/workspace/personal" i
  for i in 1 2 3; do
    setup_git_repo_with_remote "$ws/repo$i" "git@github.com:user/repo$i.git"
  done
  cd "$HOME"

  GAS_REMOTE_ACCESS_CHECK=false PATH="$GIT_STUB_BIN:$PATH" \
    rewrite_workspace_remotes "$ws" "gh-personal" > /dev/null 2>&1

  [ ! -s "$GIT_STUB_LOG" ]
  [ "$(git -C "$ws/repo1" remote get-url origin)" = "git@gh-personal:user/repo1.git" ]
}

# --- Issue #153: documented probe env-value fallbacks (cap floor, default TTL) ---

@test "GAS_PROBE_PARALLEL=0 raises the cap to the documented floor of 1 and still drains (issue #153)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  local ws="$HOME/workspace/personal" i
  for i in 1 2 3; do
    setup_git_repo_with_remote "$ws/repo$i" "git@github.com:user/repo$i.git"
  done
  cd "$HOME"

  # The cap floor raises 0 to 1, so the drain still runs every probe and
  # rewrites every repo; a cap left at 0 would make each batch check fail
  # with a division-by-zero arithmetic error instead.
  GAS_REMOTE_ACCESS_CHECK=true GAS_PROBE_PARALLEL=0 PATH="$GIT_STUB_BIN:$PATH" \
    rewrite_workspace_remotes "$ws" "gh-personal" > "$TEST_TEMP_DIR/drain.log" 2>&1

  [ "$(ls_remote_call_count)" -eq 3 ]
  # Positive form: count the matches and assert zero — on the pinned
  # bats-core v1.14.0 a bang-prefixed `! grep -q` fails the test too, but
  # the count form keeps the pattern visible in bats' failure output.
  [ "$(grep -c 'division by 0' "$TEST_TEMP_DIR/drain.log")" -eq 0 ]
  for i in 1 2 3; do
    [ "$(git -C "$ws/repo$i" remote get-url origin)" = "git@gh-personal:user/repo$i.git" ]
  done
}

@test "non-numeric GAS_PROBE_PARALLEL falls back to the documented cap of 4 (issue #153)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_sleep_stub

  local ws="$HOME/workspace/personal" i
  for i in 1 2 3 4 5; do
    setup_git_repo_with_remote "$ws/repo$i" "git@github.com:user/repo$i.git"
  done
  cd "$HOME"

  # The non-numeric value falls back to the documented cap of 4: five 2s
  # probes overlap into two ~2s rounds (~4s), where the floor's cap of 1
  # would need five serial rounds (~10s) and blow the bound.
  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_SLEEP=2 GAS_PROBE_PARALLEL=abc \
    PATH="$GIT_STUB_BIN:$PATH" \
    run assert_completes_within 8 rewrite_workspace_remotes "$ws" "gh-personal"
  [ "$status" -eq 0 ]
  [ "$(ls_remote_call_count)" -eq 5 ]

  for i in 1 2 3 4 5; do
    [ "$(git -C "$ws/repo$i" remote get-url origin)" = "git@gh-personal:user/repo$i.git" ]
  done
}

@test "non-numeric GAS_PROBE_CACHE_TTL falls back to the default 300s TTL (issue #153)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  # The non-numeric value falls back to the documented default of 300s, so
  # the verdict cache stays enabled: with the per-run memo cleared, the
  # second probe is answered from the persistent cache instead of re-running.
  GAS_PROBE_CACHE_TTL=abc GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"
  [ "$(ls_remote_call_count)" -eq 1 ]

  GAS_PROBE_MEMO=""
  GAS_PROBE_CACHE_TTL=abc GAS_REMOTE_ACCESS_CHECK=true PATH="$GIT_STUB_BIN:$PATH" \
    probe_remote_access "git@github.com:user/repo.git" "gh-personal"
  [ "$(ls_remote_call_count)" -eq 1 ]
}

@test "alias and key lookups do not re-parse state per repo (issue #121)" {
  create_test_state
  save_state
  setup_jq_stub
  # The jq stub logs to the path baked into it at creation time (issue #150),
  # so directly-called functions are logged without this export; it stays only
  # for parity with the current.bats/list.bats env convention.
  export JQ_CALLS_LOG

  # Stale-alias remotes force a host_is_github_alias lookup per repo; the
  # old code re-parsed the whole STATE_JSON with jq on every one.
  cat > "$SSH_CONFIG" <<'EOF'
Host gh-old
  HostName github.com
  User git
EOF
  local ws="$HOME/workspace/personal" i
  for i in 1 2 3 4 5; do
    setup_git_repo_with_remote "$ws/repo$i" "git@gh-old:user/repo$i.git"
  done
  cd "$HOME"

  PATH="$STUB_BIN:$PATH" rewrite_workspace_remotes "$ws" "gh-personal" > /dev/null 2>&1

  # One account-count parse + one cached projection for the whole run,
  # independent of the repo count (was one jq per repo before the memo).
  [ "$(jq_call_count)" -le 2 ]
  for i in 1 2 3 4 5; do
    [ "$(git -C "$ws/repo$i" remote get-url origin)" = "git@gh-personal:user/repo$i.git" ]
  done
}

@test "ssh_config_hostname_for memoizes per host (issue #121)" {
  cat > "$SSH_CONFIG" <<'EOF'
Host gh-old
  HostName github.com
  User git
EOF
  # Instrument awk via a PATH stub that logs every invocation.
  local real_awk
  real_awk="$(command -v awk)"
  mkdir -p "$TEST_TEMP_DIR/awkbin"
  cat > "$TEST_TEMP_DIR/awkbin/awk" <<EOF
#!/usr/bin/env bash
echo "awk-call \$1" >> "$TEST_TEMP_DIR/awk-calls.log"
exec "$real_awk" "\$@"
EOF
  chmod +x "$TEST_TEMP_DIR/awkbin/awk"

  PATH="$TEST_TEMP_DIR/awkbin:$PATH" ssh_config_hostname_for_set "gh-old"
  [ "$SSH_CONFIG_HOSTNAME_RESULT" = "github.com" ]
  PATH="$TEST_TEMP_DIR/awkbin:$PATH" ssh_config_hostname_for_set "gh-old"
  PATH="$TEST_TEMP_DIR/awkbin:$PATH" ssh_config_hostname_for_set "gh-old"
  [ "$(wc -l < "$TEST_TEMP_DIR/awk-calls.log" | tr -d ' ')" -eq 1 ]

  # A different host costs exactly one more lookup.
  PATH="$TEST_TEMP_DIR/awkbin:$PATH" ssh_config_hostname_for_set "gh-other"
  [ "$(wc -l < "$TEST_TEMP_DIR/awk-calls.log" | tr -d ' ')" -eq 2 ]
}

# --- Issue #108 / F-CLEAN-001: rewrite_repo_remotes structure ---------------

@test "rewrite_repo_remotes keeps the extracted classifier + single apply helper structure (issue #108)" {
  # AC1: at most 60 lines (awk line count), one classifier, one apply helper,
  # and the repeated dry-run/probe/log block exists exactly once.
  local src="$PROJECT_ROOT/lib/applicators/remotes.sh"
  local lines
  lines=$(awk '/^rewrite_repo_remotes\(\)/{s=NR} s&&/^}/{print NR-s+1; exit}' "$src")
  [ "$lines" -le 60 ]
  [ "$(grep -c '^classify_remote_url() {' "$src")" -eq 1 ]
  [ "$(grep -c '^apply_remote_rewrite() {' "$src")" -eq 1 ]
  [ "$(grep -c 'access not probed in dry-run' "$src")" -eq 1 ]
}

# --- Issue #115 / F-DEAD-003: the drain emitter routes through the one classifier

@test "gas_probe_requests_for_repos emits probe requests exactly for classifier rewrites (issue #115)" {
  # AC1: every URL shape the serial path would probe emits exactly one request
  # in the resolvable git@github.com:<path> form, and every shape it would not
  # probe emits none — both sides of the emitter's rewrite branch.
  create_test_state
  save_state

  # gh-old is no longer in config.json, but ~/.ssh/config still maps it to
  # github.com, so it is a GitHub alias and may be rewritten (issue #71).
  cat > "$SSH_CONFIG" <<'EOF'
Host gh-old
  HostName github.com
  User git
EOF

  local ws="$HOME/workspace/personal"
  setup_git_repo_with_remote "$ws/repo-scp" "git@github.com:user/repo-scp.git"
  setup_git_repo_with_remote "$ws/repo-https" "https://github.com/user/repo-https.git"
  setup_git_repo_with_remote "$ws/repo-sshurl" "ssh://git@github.com/user/repo-sshurl.git"
  setup_git_repo_with_remote "$ws/repo-stale" "git@gh-old:user/repo-stale.git"
  setup_git_repo_with_remote "$ws/repo-stalessh" "ssh://git@gh-old/user/repo-stalessh.git"
  setup_git_repo_with_remote "$ws/repo-dotted" "git@gitlab.com:user/repo-dotted.git"
  setup_git_repo_with_remote "$ws/repo-other" "https://gitlab.com/user/repo-other.git"
  setup_git_repo_with_remote "$ws/repo-already" "git@gh-personal:user/repo-already.git"

  local out
  out=$(gas_probe_requests_for_repos "$(printf '%s\n' \
    "$ws/repo-scp" "$ws/repo-https" "$ws/repo-sshurl" "$ws/repo-stale" \
    "$ws/repo-stalessh" "$ws/repo-dotted" "$ws/repo-other" "$ws/repo-already")" \
    "gh-personal")

  # The five rewrite shapes emit the resolvable probe form, one request each.
  grep -q $'git@github.com:user/repo-scp.git\tgh-personal' <<< "$out"
  grep -q $'git@github.com:user/repo-https.git\tgh-personal' <<< "$out"
  grep -q $'git@github.com:user/repo-sshurl.git\tgh-personal' <<< "$out"
  grep -q $'git@github.com:user/repo-stale.git\tgh-personal' <<< "$out"
  grep -q $'git@github.com:user/repo-stalessh.git\tgh-personal' <<< "$out"
  # Non-rewrite shapes emit nothing: dotted real host, other URL format,
  # already on the target alias.
  run grep -q 'repo-dotted' <<< "$out"
  [ "$status" -ne 0 ]
  run grep -q 'repo-other' <<< "$out"
  [ "$status" -ne 0 ]
  run grep -q 'repo-already' <<< "$out"
  [ "$status" -ne 0 ]
  [ "$(grep -c '' <<< "$out")" -eq 5 ]
}

@test "gas_probe_requests_for_repos keeps no private URL-shape classification (issue #115)" {
  # AC1: the drain emitter routes every URL shape through classify_remote_url
  # — the same helper the serial rewrite path uses — and carries no private
  # case or regex of its own, so URL-shape knowledge lives in exactly one
  # place (F-CLEAN-001 / F-DEAD-003). The emitter moved to remotes_probe.sh
  # in the issue #175 split; classify_remote_url stays in the remotes.sh parent.
  local src="$PROJECT_ROOT/lib/applicators/remotes_probe.sh"
  local body
  body=$(awk '/^gas_probe_requests_for_repos\(\)/{s=1} s{print} s&&/^}/{exit}' "$src")
  [ -n "$body" ]
  grep -q 'classify_remote_url' <<< "$body"
  run grep -q 'case "\$origin_url"' <<< "$body"
  [ "$status" -ne 0 ]
  run grep -q 'https://github.com/' <<< "$body"
  [ "$status" -ne 0 ]
  run grep -q 'ssh://git@github.com/' <<< "$body"
  [ "$status" -ne 0 ]
  run grep -q '=~ \^git@' <<< "$body"
  [ "$status" -ne 0 ]
  run grep -q '=~ \^ssh://git@' <<< "$body"
  [ "$status" -ne 0 ]
}
