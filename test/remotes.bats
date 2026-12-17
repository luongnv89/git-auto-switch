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
  add_account "dev" "Developer" "gh-dev" "$HOME/.ssh/id_dev" \
    '["'"$HOME"'/workspace/a", "'"$HOME"'/workspace/b"]' "Dev User" "dev@example.com"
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
  ! echo "$repos" | grep -q "other/repo2"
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
  ! echo "$repos" | grep -q "nested"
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

@test "rewrite_repo_remotes rewrites a fully removed (unmapped) dotless alias — the reported #71 bug (AC71-2)" {
  create_test_state
  save_state

  # gh-old is gone from config.json AND has no ~/.ssh/config entry: a dotless
  # host nothing maps cannot resolve, so it is a stale gas alias and must be
  # rewritten to the workspace alias, printing Old/New.
  setup_git_repo_with_remote "$HOME/workspace/personal/repo1" "git@gh-old:owner/repo.git"

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal" > "$TEST_TEMP_DIR/rewrite.log" 2>&1

  cd "$HOME/workspace/personal/repo1"
  local new_url
  new_url=$(git remote get-url origin)
  [ "$new_url" = "git@gh-personal:owner/repo.git" ]
  [ "$GAS_REWRITE_RESULT" = "rewritten" ]
  grep -q "Old: git@gh-old:owner/repo.git" "$TEST_TEMP_DIR/rewrite.log"
  grep -q "New: git@gh-personal:owner/repo.git" "$TEST_TEMP_DIR/rewrite.log"
}

@test "rewrite_repo_remotes rewrites a configured gas alias host (issue #71)" {
  create_test_state
  save_state

  # gh-personal is a configured alias in config.json — a remote already on
  # another configured alias (none here) ... use a second configured alias.
  init_state
  add_account "personal" "Personal" "gh-personal" "$HOME/.ssh/id_personal" \
    '["'"$HOME"'/workspace/personal"]' "John Doe" "john@personal.com"
  add_account "work" "Work" "gh-work" "$HOME/.ssh/id_work" \
    '["'"$HOME"'/workspace/work"]' "John Work" "john@work.com"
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

@test "unknown_alias_in_remote detects unknown bare alias (issue #71)" {
  local result
  result=$(unknown_alias_in_remote "git@gh-old:owner/repo.git" "gh-personal")
  [ "$result" = "gh-old" ]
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

  rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal" "dry-run"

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
  ! repo_is_excluded "$dir"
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

# Stub git so `ls-remote` is answered by the stub (offline) while every other
# git call delegates to the real binary. GIT_STUB_LS_REMOTE_RC controls the exit
# code, GIT_STUB_LS_REMOTE_ERR the captured stderr (used to classify the
# probe outcome); GIT_STUB_LOG records the invocation incl. GIT_SSH_COMMAND.
setup_git_ls_remote_stub() {
  GIT_STUB_BIN="$TEST_TEMP_DIR/gitstub"
  GIT_STUB_LOG="$TEST_TEMP_DIR/git-stub.log"
  mkdir -p "$GIT_STUB_BIN"
  touch "$GIT_STUB_LOG"
  local real_git
  real_git="$(command -v git)"
  cat > "$GIT_STUB_BIN/git" <<STUBEOF
#!/usr/bin/env bash
if [[ "\$1" == "ls-remote" ]]; then
  echo "ls-remote url=\$2 GIT_SSH_COMMAND=\$GIT_SSH_COMMAND" >> "$GIT_STUB_LOG"
  if [[ -n "\${GIT_STUB_LS_REMOTE_ERR:-}" ]]; then
    echo "\$GIT_STUB_LS_REMOTE_ERR" >&2
  fi
  exit "\${GIT_STUB_LS_REMOTE_RC:-0}"
fi
exec "$real_git" "\$@"
STUBEOF
  chmod +x "$GIT_STUB_BIN/git"
}

# Pre-seed known_hosts with a pinned github.com entry so the probe does not
# shell out to ssh-keyscan.
seed_known_hosts() {
  printf 'github.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFakePinnedKeyForTests\n' \
    > "$HOME/.ssh/known_hosts"
}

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
  ! grep -q -- "accept-new" "$GIT_STUB_LOG"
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

  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_LS_REMOTE_RC=128 PATH="$GIT_STUB_BIN:$PATH" \
    rewrite_repo_remotes "$HOME/workspace/personal/repo1" "gh-personal" "dry-run"
  [ "$GAS_REWRITE_RESULT" = "rewritten" ]
  [ ! -s "$GIT_STUB_LOG" ]

  cd "$HOME/workspace/personal/repo1"
  [ "$(git remote get-url origin)" = "git@github.com:user/repo.git" ]
}

# --- Issue #98: key path quoted as one shell word in GIT_SSH_COMMAND -------

@test "probe_remote_access passes a spaced key path as a single quoted shell word" {
  init_state
  add_account "personal" "Personal" "gh-personal" "$HOME/.ssh/my keys/id_rsa" \
    '["'"$HOME"'/workspace/personal"]' "John Doe" "john@personal.com"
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
  ! grep -q -- "-i $HOME/.ssh/my keys/id_rsa" "$GIT_STUB_LOG"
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
