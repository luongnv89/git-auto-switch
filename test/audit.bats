#!/usr/bin/env bats

load test_helper

setup_git_repo() {
  local repo_path="$1"
  local email="$2"

  mkdir -p "$repo_path"
  cd "$repo_path"
  git init -q
  git config user.name "Test User"
  git config user.email "$email"
  # Create a dummy remote
  git remote add origin "git@github.com:test/repo.git"
}

@test "audit detects email mismatch in repository" {
  create_test_state
  save_state

  # Create a repo with wrong email
  setup_git_repo "$HOME/workspace/personal/repo1" "wrong@email.com"

  # Source audit command
  source "$PROJECT_ROOT/lib/commands/audit.sh"

  cd "$HOME/workspace/personal/repo1"

  # Check the repo email vs expected
  local repo_email expected_email
  repo_email=$(git config user.email)
  expected_email="john@personal.com"

  [ "$repo_email" = "wrong@email.com" ]
  [ "$repo_email" != "$expected_email" ]
}

@test "audit detects remote not using SSH alias" {
  create_test_state
  save_state

  setup_git_repo "$HOME/workspace/personal/repo1" "john@personal.com"

  cd "$HOME/workspace/personal/repo1"

  local origin_url
  origin_url=$(git remote get-url origin)

  # Remote uses github.com but not the SSH alias
  echo "$origin_url" | grep -q "github.com"
  run grep -q "gh-personal" <<< "$origin_url"
  [ "$status" -ne 0 ]
}

@test "audit fix removes local user.email" {
  create_test_state
  save_state

  setup_git_repo "$HOME/workspace/personal/repo1" "wrong@email.com"

  cd "$HOME/workspace/personal/repo1"

  # Verify local email is set
  local before_email
  before_email=$(git config --local user.email 2>/dev/null || echo "")
  [ "$before_email" = "wrong@email.com" ]

  # Simulate fix by unsetting local email
  git config --unset user.email

  # Verify local email is removed
  local after_email
  after_email=$(git config --local user.email 2>/dev/null || echo "")
  [ -z "$after_email" ]
}

@test "audit reports unreadable repo instead of aborting (F-BUG-003)" {
  create_test_state
  save_state

  setup_git_repo "$HOME/workspace/personal/good" "wrong@email.com"
  touch "$HOME/workspace/personal/bad-is-a-file"

  source "$PROJECT_ROOT/lib/commands/audit.sh"

  # Shadow discovery so one entry cannot be entered (cd fails on a file),
  # exactly like an unreadable repo directory would.
  find_git_repos() {
    echo "$HOME/workspace/personal/good"
    echo "$HOME/workspace/personal/bad-is-a-file"
  }

  run cmd_audit

  unset -f find_git_repos

  [ "$status" -eq 1 ]
  # The unreadable entry is reported ...
  [[ "$output" == *"bad-is-a-file"* ]]
  [[ "$output" == *"Failed to audit"* ]]
  # ... and the audit still ran to completion over the good repo
  [[ "$output" == *"Audit Summary"* ]]
  [[ "$output" == *"good"* ]]
}

@test "audit does not abort when it cannot return to previous directory (F-BUG-003)" {
  create_test_state
  save_state

  setup_git_repo "$HOME/workspace/personal/repo1" "wrong@email.com"

  source "$PROJECT_ROOT/lib/commands/audit.sh"

  # Delete the cwd so the post-repo `cd` back fails: the old code ran
  # `exit 1` here and aborted the whole audit without a summary.
  local doomed="$TEST_TEMP_DIR/doomed-cwd"
  mkdir -p "$doomed"
  cd "$doomed"
  rm -rf "$doomed"

  run cmd_audit
  cd "$HOME" || true

  [ "$status" -eq 1 ]
  [[ "$output" == *"Audit Summary"* ]]
  [[ "$output" == *"repo1"* ]]
  [[ "$output" == *"Failed to audit"* ]]
}

# --- Issue #71: unknown alias detection in audit ---

@test "audit detects remote with unknown SSH alias (issue #71)" {
  create_test_state
  save_state

  # A stale GitHub alias: ~/.ssh/config maps gh-old to github.com, so gas
  # apply would rewrite this remote and audit still flags it — issue #169
  # keeps reporting exactly the hosts apply would touch.
  cat > "$SSH_CONFIG" <<'SSHEOF'
Host gh-old
  HostName github.com
SSHEOF

  mkdir -p "$HOME/workspace/personal/repo1"
  cd "$HOME/workspace/personal/repo1"
  git init -q
  git config user.name "Test User"
  git config user.email "john@personal.com"
  git remote add origin "git@gh-old:owner/repo.git"

  source "$PROJECT_ROOT/lib/commands/audit.sh"
  cd "$HOME"

  GAS_SCAN_CACHE_TTL=0 run cmd_audit
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown alias"* ]]
}

@test "audit does not flag an unmapped dotless host that apply leaves unchanged (issue #169)" {
  create_test_state
  save_state

  # Internal-host remote: no ~/.ssh/config entry for 'git' and not a
  # configured alias, so host_is_github_alias returns 1 and gas apply leaves
  # the remote unchanged. Audit must not report '[unknown alias: git]'
  # (issue #169 AC1), and the audit stays clean.
  mkdir -p "$HOME/workspace/personal/repo1"
  cd "$HOME/workspace/personal/repo1"
  git init -q
  git config user.name "Test User"
  git config user.email "john@personal.com"
  git remote add origin "git@git:org/repo.git"

  source "$PROJECT_ROOT/lib/commands/audit.sh"
  cd "$HOME"

  GAS_SCAN_CACHE_TTL=0 run cmd_audit
  [ "$status" -eq 0 ]
  [[ "$output" != *"unknown alias"* ]]
}

# --- Issue #74: .gas-exclude respected by audit ---

@test "audit skips repos with .gas-exclude (issue #74)" {
  create_test_state
  save_state

  mkdir -p "$HOME/workspace/personal/repo1"
  cd "$HOME/workspace/personal/repo1"
  git init -q
  git config user.name "Test User"
  git config user.email "wrong@email.com"
  git remote add origin "git@github.com:test/repo.git"
  touch "$HOME/workspace/personal/repo1/.gas-exclude"

  source "$PROJECT_ROOT/lib/commands/audit.sh"
  cd "$HOME"

  GAS_SCAN_CACHE_TTL=0 run cmd_audit
  # Should not report issues for the excluded repo
  [[ "$output" == *"Skipped excluded repository"* ]]
  [[ "$output" != *"Issues in: $HOME/workspace/personal/repo1"* ]]
}

# --- Issues #116/#121: audit-loop fork reduction and fix-mode probe drain ---

@test "audit spawns at most two git forks per repo and no per-repo jq (issue #121)" {
  create_test_state
  save_state

  # Three correctly configured repos: expected email, alias remote.
  local i
  for i in 1 2 3; do
    mkdir -p "$HOME/workspace/personal/repo$i"
    cd "$HOME/workspace/personal/repo$i"
    git init -q
    git config user.name "Test User"
    git config user.email "john@personal.com"
    git remote add origin "git@gh-personal:user/repo$i.git"
  done
  cd "$HOME"

  # Instrument git and jq via PATH stubs that log every invocation.
  setup_jq_stub
  export JQ_CALLS_LOG
  local real_git
  real_git="$(command -v git)"
  cat > "$STUB_BIN/git" <<EOF
#!/usr/bin/env bash
echo "git \$*" >> "$TEST_TEMP_DIR/git-calls.log"
exec "$real_git" "\$@"
EOF
  chmod +x "$STUB_BIN/git"

  source "$PROJECT_ROOT/lib/commands/audit.sh"

  GAS_SCAN_CACHE_TTL=0 PATH="$STUB_BIN:$PATH" run cmd_audit
  [ "$status" -eq 0 ]

  # Exactly two git reads per repo (email + origin URL) — the per-repo pwd
  # fork is gone and no other git call sneaks into the loop.
  [ "$(wc -l < "$TEST_TEMP_DIR/git-calls.log" | tr -d ' ')" -eq 6 ]

  # The repo loop adds no jq parses: the same run over one repo would cost
  # the identical count (state load + cached projections only).
  local three_repo_jq
  three_repo_jq=$(jq_call_count)
  mkdir -p "$HOME/workspace/personal/repo4"
  cd "$HOME/workspace/personal/repo4"
  git init -q
  git config user.email "john@personal.com"
  git remote add origin "git@gh-personal:user/repo4.git"
  cd "$HOME"
  : > "$TEST_TEMP_DIR/git-calls.log"
  setup_jq_stub
  : > "$JQ_CALLS_LOG"
  GAS_SCAN_CACHE_TTL=0 PATH="$STUB_BIN:$PATH" run cmd_audit
  [ "$status" -eq 0 ]
  [ "$(jq_call_count)" -eq "$three_repo_jq" ]
  [ "$(wc -l < "$TEST_TEMP_DIR/git-calls.log" | tr -d ' ')" -eq 8 ]
}

@test "audit --fix drains access probes up front and probes each repo once (issue #116)" {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  # Three repos with the right email but a github.com remote (needs fixing).
  local i
  for i in 1 2 3; do
    mkdir -p "$HOME/workspace/personal/repo$i"
    cd "$HOME/workspace/personal/repo$i"
    git init -q
    git config user.name "Test User"
    git config user.email "john@personal.com"
    git remote add origin "git@github.com:user/repo$i.git"
  done
  cd "$HOME"

  # Log every git call so the probe/rewrite ordering is observable.
  local real_git
  real_git="$(command -v git)"
  cat > "$GIT_STUB_BIN/git" <<STUBEOF
#!/usr/bin/env bash
if [[ "\$1" == "ls-remote" ]]; then
  echo "ls-remote url=\$2" >> "$GIT_STUB_LOG"
  exit "\${GIT_STUB_LS_REMOTE_RC:-0}"
fi
echo "git \$*" >> "$GIT_STUB_LOG"
exec "$real_git" "\$@"
STUBEOF
  chmod +x "$GIT_STUB_BIN/git"

  source "$PROJECT_ROOT/lib/commands/audit.sh"

  GAS_REMOTE_ACCESS_CHECK=true GAS_SCAN_CACHE_TTL=0 PATH="$GIT_STUB_BIN:$PATH" run cmd_audit --fix
  [ "$status" -eq 1 ]
  [[ "$output" == *"Fixed 3 issue(s)"* ]]

  # Each mismatched remote was probed exactly once.
  [ "$(ls_remote_call_count)" -eq 3 ]
  for i in 1 2 3; do
    [ "$(git -C "$HOME/workspace/personal/repo$i" remote get-url origin)" = "git@gh-personal:user/repo$i.git" ]
  done

  # Every probe completed before the first rewrite: the drain ran up front
  # instead of interleaving one serial probe per repo.
  local first_seturl_line last_lsremote_line
  first_seturl_line=$(grep -n 'remote set-url' "$GIT_STUB_LOG" | head -n1 | cut -d: -f1)
  last_lsremote_line=$(grep -n 'ls-remote' "$GIT_STUB_LOG" | tail -n1 | cut -d: -f1)
  [ -n "$first_seturl_line" ]
  [ -n "$last_lsremote_line" ]
  [ "$last_lsremote_line" -lt "$first_seturl_line" ]
}

@test "audit --help prints usage without auditing (issue #214)" {
  create_test_state
  save_state

  run_gas audit --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas audit [--fix]"* ]]
  [[ "$output" != *"Repository Audit"* ]]
}

@test "audit rejects an unknown flag before or after --fix and fixes nothing (issue #214)" {
  create_test_state
  save_state
  setup_git_repo "$HOME/workspace/personal/repo1" "wrong@email.com"

  run_gas audit --bogus
  assert_usage_error audit "Unknown option for 'audit': --bogus"
  run_gas audit --bogus --fix
  assert_usage_error audit "Unknown option for 'audit': --bogus"
  run_gas audit --fix --bogus
  assert_usage_error audit "Unknown option for 'audit': --bogus"
  run_gas audit extra
  assert_usage_error audit "Unexpected extra argument for 'audit': extra"
  [ "$(git -C "$HOME/workspace/personal/repo1" config --local user.email)" = "wrong@email.com" ]
}

@test "audit accepts only the account's exact alias as the remote host (issue #214)" {
  create_test_state
  # The other account's alias contains this account's alias.
  add_account "$(account_json \
    --arg id "personal2" --arg name "Personal 2" --arg ssh_alias "gh-personal2" \
    --arg ssh_key_path "$HOME/.ssh/id_personal2" \
    --argjson workspaces '["'"$HOME"'/workspace/personal2"]' \
    --arg git_name "John Doe" --arg git_email "john@personal2.com")"
  save_state
  local repo="$HOME/workspace/personal/repo1" url
  setup_git_repo "$repo" "john@personal.com"
  cd "$HOME"
  export GAS_REMOTE_ACCESS_CHECK=false

  # The last two are non-GitHub hosts, which apply leaves unchanged.
  for url in "git@gh-personal:o/r.git" "ssh://git@gh-personal/o/r.git" \
    "git@git:o/r.git" "git@gitlab.com:o/github.com-tools.git"; do
    git -C "$repo" remote set-url origin "$url"
    run_gas audit
    [ "$status" -eq 0 ]
    [[ "$output" == *"Issues found: 0"* ]]
  done

  for url in "git@gh-personal2:o/gh-personal-tools.git" \
    "ssh://git@gh-personal2/o/gh-personal-tools.git" \
    "https://github.com/o/gh-personal-tools.git"; do
    git -C "$repo" remote set-url origin "$url"
    run_gas audit
    [ "$status" -eq 1 ]
    [[ "$output" == *"Actual URL:     $url"* ]]
    [[ "$output" != *"unknown alias"* ]]
    [[ "$output" == *"Issues found: 1"* ]]

    run_gas audit --fix
    [ "$(git -C "$repo" remote get-url origin)" = "git@gh-personal:o/gh-personal-tools.git" ]
  done
}
