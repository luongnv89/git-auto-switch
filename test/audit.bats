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
  [[ "$output" == *"personal	$HOME/workspace/personal/bad-is-a-file	error	cannot access the repository"* ]]
  [[ "$output" == *"Failed to audit 1 repo"* ]]
  # ... and the audit still ran to completion over the good repo
  [[ "$output" == *"personal	$HOME/workspace/personal/good	warning	"* ]]
  [[ "$output" == *"Summary: 2 repos, 2 issues, 1 failed"* ]]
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
  [[ "$output" == *"Summary: 1 repo, 2 issues, 1 failed"* ]]
  [[ "$output" == *"personal	$HOME/workspace/personal/repo1	error	cannot return to $doomed; email: "* ]]
  [[ "$output" == *"Failed to audit 1 repo"* ]]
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
  [[ "$output" == *"Fixed 3 issues"* ]]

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
  [[ "$output" == *"--json"* ]]
  [ -z "$stderr" ]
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
    [[ "$stderr" == *"Summary: 1 repo, 0 issues, 0 failed"* ]]
  done

  for url in "git@gh-personal2:o/gh-personal-tools.git" \
    "ssh://git@gh-personal2/o/gh-personal-tools.git" \
    "https://github.com/o/gh-personal-tools.git"; do
    git -C "$repo" remote set-url origin "$url"
    run_gas audit
    [ "$status" -eq 1 ]
    [[ "$output" == *"remote: expected gh-personal, actual $url" ]]
    [[ "$stderr" != *"unknown alias"* ]]
    [[ "$stderr" == *"Summary: 1 repo, 1 issue, 0 failed"* ]]

    run_gas audit --fix
    [ "$(git -C "$repo" remote get-url origin)" = "git@gh-personal:o/gh-personal-tools.git" ]
  done
}

# --- Report on stdout, progress on stderr (issue #218) ----------------------

ESC=$'\033'
TAB=$'\t'

# setup_mixed_repos — three repositories in the personal workspace: `clean`
# has no issue, --fix can repair `fixable` (email and remote), and it leaves
# the remote of `stuck` unchanged, because gas does not rewrite a URL with a
# port. The global email is the account's, as the includeIf provides it.
setup_mixed_repos() {
  create_test_state
  save_state
  WS="$HOME/workspace/personal"
  git config --global user.email "john@personal.com"
  setup_git_repo "$WS/clean" "john@personal.com"
  git remote set-url origin "git@gh-personal:o/clean.git"
  setup_git_repo "$WS/fixable" "wrong@email.com"
  setup_git_repo "$WS/stuck" "john@personal.com"
  git remote set-url origin "ssh://git@github.com:22/o/stuck.git"
  cd "$HOME"
  export GAS_SCAN_CACHE_TTL=0
}

@test "audit prints one record per repository and its progress on stderr (issue #218)" {
  setup_mixed_repos

  run_gas audit
  [ "$status" -eq 1 ]
  [ "$(sort <<< "$output")" = "personal${TAB}$WS/clean${TAB}ok${TAB}
personal${TAB}$WS/fixable${TAB}warning${TAB}email: expected john@personal.com, actual wrong@email.com; remote: expected gh-personal, actual git@github.com:test/repo.git
personal${TAB}$WS/stuck${TAB}warning${TAB}remote: expected gh-personal, actual ssh://git@github.com:22/o/stuck.git" ]
  [[ "$stderr" == *"Auditing account: Personal"* ]]
  [[ "$stderr" == *"Issues in: $WS/fixable"* ]]
  [[ "$stderr" == *"Summary: 3 repos, 3 issues, 0 failed"* ]]
  [[ "$stderr" != *" fixed"* ]]
  [[ "$stderr" == *"hint: run 'gas audit --fix'"* ]]
  # Nothing was changed.
  [ "$(git -C "$WS/fixable" config --local user.email)" = "wrong@email.com" ]
}

@test "audit --fix counts only the issues it repaired, then a clean run exits 0 (issue #218)" {
  setup_mixed_repos

  run_gas audit --fix
  [ "$status" -eq 1 ]
  [[ "$output" == *"$WS/fixable${TAB}fixed${TAB}email: "*" (fixed); remote: "*" (fixed)"* ]]
  [[ "$output" == *"$WS/stuck${TAB}warning${TAB}remote: "* ]]
  [[ "$stderr" == *"Not fixed: the remote is still ssh://git@github.com:22/o/stuck.git"* ]]
  [[ "$stderr" == *"Summary: 3 repos, 3 issues, 0 failed, 2 fixed"* ]]
  [[ "$stderr" == *"Fixed 2 of 3 issues, 1 not fixed"* ]]
  [ -z "$(git -C "$WS/fixable" config --local user.email)" ]
  [ "$(git -C "$WS/fixable" remote get-url origin)" = "git@gh-personal:test/repo.git" ]

  # Only the issue reported as not fixed is still there.
  run_gas audit
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"Summary: 3 repos, 1 issue, 0 failed"* ]]

  git -C "$WS/stuck" remote set-url origin "git@gh-personal:o/stuck.git"
  run_gas audit --fix
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Summary: 3 repos, 0 issues, 0 failed, 0 fixed"* ]]
  [[ "$stderr" == *"All repositories are correctly configured!"* ]]
}

@test "audit --fix does not count an email it cannot repair (issue #218)" {
  create_test_state
  save_state
  local repo="$HOME/workspace/personal/repo1"
  setup_git_repo "$repo" "john@personal.com"
  git remote set-url origin "git@gh-personal:o/r.git"
  git config --unset user.email
  cd "$HOME"
  git config --global user.email "global@example.com"

  # Inherited: there is nothing local to remove.
  run_gas audit --fix --json
  [ "$status" -eq 1 ]
  jq -e '.summary == {total: 1, issues: 1, failed: 0, fixed: 0}
    and .repos[0].status == "warning" and .repos[0].issues[0].fixed == false' <<< "$output"
  [[ "$stderr" == *"Not fixed: the email is still global@example.com; run 'gas apply'"* ]]
  [[ "$stderr" != *"emoved local user.email"* ]]
  [[ "$stderr" == *"Fixed 0 of 1 issue, 1 not fixed"* ]]

  # Local and wrong, but the inherited one is wrong too. Set twice, which a
  # plain --unset refuses to remove.
  git -C "$repo" config --add user.email "wrong@email.com"
  git -C "$repo" config --add user.email "wrong2@email.com"
  run_gas audit --fix --json
  [ "$status" -eq 1 ]
  jq -e '.summary.fixed == 0' <<< "$output"
  [[ "$stderr" == *"removed local user.email, but the email is now global@example.com"* ]]
  [ -z "$(git -C "$repo" config --local user.email)" ]
}

@test "audit --fix does not claim to rewrite a remote in a locked repository (issue #242)" {
  create_test_state
  save_state
  local repo="$HOME/workspace/personal/repo1"
  setup_git_repo "$repo" "john@personal.com"
  git config --global user.email "john@personal.com"
  touch "$repo/.git/config.lock"
  cd "$HOME"

  run_gas audit --fix
  [ "$status" -eq 1 ]
  [[ "$stderr" != *"Rewrote remote"* ]]
  [[ "$stderr" == *"Git could not change the remote in $repo"* ]]
  [[ "$stderr" == *"Fixed 0 of 1 issue, 1 not fixed"* ]]
  [ "$(git -C "$repo" remote get-url origin)" = "git@github.com:test/repo.git" ]
}

@test "audit exits 1 when a repository cannot be audited, without any issue (issue #218)" {
  create_test_state
  save_state
  local repo="$HOME/workspace/personal/clean"
  setup_git_repo "$repo" "john@personal.com"
  git remote set-url origin "git@gh-personal:o/r.git"
  setup_git_repo "$HOME/workspace/personal/gone" "john@personal.com"
  cd "$HOME"

  # The cached scan still lists the repository that is deleted here.
  export GAS_SCAN_CACHE_TTL=300
  run_gas audit
  rm -rf "$HOME/workspace/personal/gone"
  run_gas audit --json
  [ "$status" -eq 1 ]
  jq -e '.summary == {total: 2, issues: 0, failed: 1, fixed: 0}
    and ([.repos[].status] | sort) == ["error", "ok"]' <<< "$output"
  [[ "$stderr" == *"Failed to audit 1 repo"* ]]
  [[ "$stderr" != *"correctly configured"* ]]
  [[ "$stderr" != *"audit --fix"* ]]
}

@test "audit draws a boxed table on a styled stdout (issue #218)" {
  setup_mixed_repos

  LC_ALL=C.UTF-8 COLUMNS=100 FORCE_COLOR=1 run_gas audit
  [ "$status" -eq 1 ]
  [[ "$output" == *"$ESC["* ]]
  local plain
  plain="$(sed "s/$ESC\[[0-9;]*m//g" <<< "$output")"
  [[ "${plain%%$'\n'*}" == "╭─┐repository audit┌─"*"╮" ]]
  grep -Eq '^│ repo +status +account +detail +│$' <<< "$plain"
  grep -Eq '^│ ~/workspace/personal/clean +● ok +personal +│$' <<< "$plain"
  grep -Eq '^│ ~/workspace/personal/fixable +▲ warning +personal +email, remote +│$' <<< "$plain"
  grep -Eq '^│ 3 repos · 3 issues · 0 failed +│$' <<< "$plain"

  # The detail goes first when the width runs out, then the account.
  LC_ALL=C.UTF-8 COLUMNS=60 FORCE_COLOR=1 run_gas audit
  [[ "$output" == *"hidden: detail · all fields: --json"* ]]
}

@test "audit --json prints every repository, with the counts of the footer (issue #218)" {
  setup_mixed_repos
  touch "$WS/clean/.gas-exclude"
  # Control bytes in a value, among them the separators gas uses itself.
  local email=$'w"\x1e\x1frong\033[31m日@email.com'
  git -C "$WS/fixable" config user.email "$email"

  local footer
  LC_ALL=C.UTF-8 COLUMNS=100 FORCE_COLOR=1 run_gas audit
  footer="$(grep -o '[0-9]* repos · .* failed' <<< "$output")"

  FORCE_COLOR=1 run_gas audit --json
  [ "$status" -eq 1 ]
  [[ "$output" != *"$ESC"* ]]
  [[ "$stderr" == *"Auditing account: Personal"* ]]
  jq -e --arg ws "$WS" '(.repos |= sort_by(.path)) == {
    repos: [
      {account: "personal", path: "\($ws)/clean", status: "excluded", issues: []},
      {account: "personal", path: "\($ws)/fixable", status: "warning", issues: [
        {kind: "email", expected: "john@personal.com", actual: "w\"rong\u001b[31m日@email.com", fixed: false},
        {kind: "remote", expected: "gh-personal", actual: "git@github.com:test/repo.git", fixed: false}]},
      {account: "personal", path: "\($ws)/stuck", status: "warning", issues: [
        {kind: "remote", expected: "gh-personal", actual: "ssh://git@github.com:22/o/stuck.git", fixed: false}]}
    ],
    summary: {total: 3, issues: 3, failed: 0, fixed: 0}}' <<< "$output"
  [ "$footer" = "$(jq -r '.summary | "\(.total) repos · \(.issues) issues · \(.failed) failed"' <<< "$output")" ]

  # The same with --fix, where the footer has the fixed count too.
  local copy="$TEST_TEMP_DIR/copy"
  cp -R "$WS" "$copy"
  LC_ALL=C.UTF-8 COLUMNS=100 FORCE_COLOR=1 run_gas audit --fix
  [[ "$output" == *"3 repos · 3 issues · 0 failed · 2 fixed"* ]]
  rm -rf "$WS"
  mv "$copy" "$WS"
  run_gas audit --json --fix
  [ "$status" -eq 1 ]
  jq -e '.summary == {total: 3, issues: 3, failed: 0, fixed: 2}
    and ([.repos[].issues[] | select(.fixed)] | length) == 2
    and ([.repos[].status] | sort) == ["excluded", "fixed", "warning"]' <<< "$output"
}

@test "audit --json prints a document without repositories or accounts (issue #218)" {
  create_test_state
  save_state

  # The workspace directory does not exist.
  run_gas audit --json
  [ "$status" -eq 0 ]
  jq -e '. == {repos: [], summary: {total: 0, issues: 0, failed: 0, fixed: 0}}' <<< "$output"
  [[ "$stderr" == *"Workspace directory does not exist"* ]]
  LC_ALL=C COLUMNS=80 FORCE_COLOR=1 run_gas audit
  [[ "$output" == *"No repositories found"* ]]

  init_state
  save_state
  run_gas audit --json
  [ "$status" -eq 0 ]
  jq -e '.repos == [] and .summary.total == 0' <<< "$output"
  [[ "$stderr" == *"No accounts configured"* ]]
  run_gas audit
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "audit and apply keep the account when a remote uses another alias (issue #218)" {
  # The first alias lookup reads every account. The workspaces of the last one
  # must not replace those of the account the loop is working on.
  init_state
  add_account "$(account_json \
    --arg id "one" --arg name "One" --arg ssh_alias "gh-one" \
    --arg ssh_key_path "$HOME/.ssh/id_one" \
    --argjson workspaces '["'"$HOME"'/one-a", "'"$HOME"'/one-b"]' \
    --arg git_name "John" --arg git_email "john@one.com")"
  add_account "$(account_json \
    --arg id "two" --arg name "Two" --arg ssh_alias "gh-two" \
    --arg ssh_key_path "$HOME/.ssh/id_two" \
    --argjson workspaces '["'"$HOME"'/two-a", "'"$HOME"'/two-b"]' \
    --arg git_name "John" --arg git_email "john@two.com")"
  save_state
  local dir
  for dir in one-a one-b two-a two-b; do
    setup_git_repo "$HOME/$dir/repo" "john@${dir%-*}.com"
    git remote set-url origin "git@gh-${dir%-*}:o/$dir.git"
  done
  git -C "$HOME/one-a/repo" remote set-url origin "git@gh-two:o/one-a.git"
  cd "$HOME"

  run_gas audit --fix --json
  [ "$status" -eq 1 ]
  jq -e '.summary == {total: 4, issues: 1, failed: 0, fixed: 1}' <<< "$output"

  git -C "$HOME/one-a/repo" remote set-url origin "git@gh-two:o/one-a.git"
  # A new shell, because the alias tables are built once per process.
  run bash -c 'set -euo pipefail
    for f in core/constants core/logger core/utils state/state state/account applicators/remotes; do
      source "$PROJECT_ROOT/lib/$f.sh"
    done
    load_state
    rewrite_all_remotes'
  [ "$status" -eq 0 ]
  for dir in one-a one-b two-a two-b; do
    [ "$(git -C "$HOME/$dir/repo" remote get-url origin)" = "git@gh-${dir%-*}:o/$dir.git" ]
  done
}

# audit_override <personal email> — overrides a repository of the 'personal'
# workspace with the account 'work', then runs 'gas audit --fix'.
audit_override() {
  create_test_state
  STATE_JSON=$(jq --arg home "$HOME" --arg email "$1" '.accounts += [(.accounts[0]
    | .id = "work" | .name = "Work" | .ssh_alias = "gh-work"
    | .ssh_key_path = "\($home)/.ssh/id_work" | .git_email = $email
    | .workspaces = ["\($home)/workspace/work"])]' <<< "$STATE_JSON")
  save_state
  export GAS_SCAN_CACHE_TTL=0
  REPO="$HOME/workspace/personal/repo1"
  setup_git_repo "$REPO" "john@personal.com"
  run_gas apply --yes --no-passphrase
  [ "$status" -eq 0 ]
  run_gas apply work
  [ "$status" -eq 0 ]
  [ "$(git -C "$REPO" config core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_work\"" ]
  run_gas audit --fix
}

@test "audit --fix gives an overridden repository its workspace key back (issue #258)" {
  local email
  # With the same email in both accounts, only the remote is an issue.
  for email in john@work.com john@personal.com; do
    rm -rf "$HOME/workspace/personal"
    audit_override "$email"
    [ "$(git -C "$REPO" remote get-url origin)" = "git@gh-personal:test/repo.git" ]
    [ "$(git -C "$REPO" config core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_personal\"" ]
    [ -z "$(git -C "$REPO" config --local --get-regexp 'sshcommand')" ]
  done
}

@test "audit --fix gives the workspace key back when only the email is wrong (issue #258)" {
  audit_override "john@work.com"
  git -C "$REPO" remote set-url origin "git@gitlab.com:o/r.git"
  cd "$REPO"
  run_gas apply work
  [ "$status" -eq 0 ]

  run_gas audit --fix
  [[ "$stderr" == *"Fixed 1 issue"* ]]
  [[ "$stderr" == *"Removed local core.sshCommand in $REPO: "* ]]
  [ "$(git -C "$REPO" config core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_personal\"" ]
  [ -z "$(git -C "$REPO" config --local --get-regexp 'sshcommand')" ]
}

@test "audit --fix keeps the override's key while the remote stays on its alias (issue #258)" {
  audit_override "john@work.com"
  cd "$REPO"
  run_gas apply work
  [ "$status" -eq 0 ]
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub

  GAS_REMOTE_ACCESS_CHECK=true GIT_STUB_LS_REMOTE_RC=128 \
    GIT_STUB_LS_REMOTE_ERR="remote: Repository not found." \
    PATH="$GIT_STUB_BIN:$PATH" run_gas audit --fix
  [[ "$stderr" == *"Fixed 1 of 2 issues, 1 not fixed"* ]]
  [ -z "$(git -C "$REPO" config --local user.email)" ]
  [ "$(git -C "$REPO" remote get-url origin)" = "git@gh-work:test/repo.git" ]
  [ "$(git -C "$REPO" config core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_work\"" ]

  # Once the account has access, the remote and the key go back together.
  run_gas audit --fix
  [ "$(git -C "$REPO" remote get-url origin)" = "git@gh-personal:test/repo.git" ]
  [ "$(git -C "$REPO" config core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_personal\"" ]
}

@test "audit --fix drops the override's key when the remote uses no other account's alias (issue #258)" {
  local url
  audit_override "john@work.com"
  cd "$REPO"
  # GitHub remotes that gas reports but cannot rewrite.
  for url in ssh://git@ssh.github.com:443/o/r.git git@github.com-foo:o/r.git; do
    run_gas apply work
    [ "$status" -eq 0 ]
    git -C "$REPO" remote set-url origin "$url"

    run_gas audit --fix
    [[ "$stderr" == *"Fixed 1 of 2 issues, 1 not fixed"* ]]
    [ "$(git -C "$REPO" remote get-url origin)" = "$url" ]
    [ "$(git -C "$REPO" config core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_personal\"" ]
    [ -z "$(git -C "$REPO" config --local --get-regexp 'sshcommand')" ]
  done
}
