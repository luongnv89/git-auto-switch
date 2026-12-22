#!/usr/bin/env bats

load test_helper

# Source the apply command for cmd_apply / apply_to_current_repo
setup_apply_command() {
  source "$PROJECT_ROOT/lib/commands/apply.sh"
}

setup_test_repo() {
  local repo_path="$1"
  local remote_url="$2"

  mkdir -p "$repo_path"
  cd "$repo_path"
  git init -q
  git config user.name "Initial Name"
  git config user.email "initial@example.com"
  if [[ -n "$remote_url" ]]; then
    git remote add origin "$remote_url"
  fi
}

@test "apply <id> sets local git identity in current repository" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]

  local local_name local_email
  local_name=$(git -C "$HOME/some/repo" config --local --get user.name)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$local_name" = "John Doe" ]
  [ "$local_email" = "john@personal.com" ]
}

@test "apply <id> rewrites github.com origin to use SSH alias" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]

  local new_url
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
}

@test "apply <id> converts HTTPS origin to SSH with alias" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "https://github.com/user/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]

  local new_url
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
}

@test "apply <id> succeeds in repository without origin remote" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" ""
  cd "$HOME/some/repo"

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]

  local local_email
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$local_email" = "john@personal.com" ]
}

@test "apply <id> works from a subdirectory of the repository" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  mkdir -p "$HOME/some/repo/src/nested"
  cd "$HOME/some/repo/src/nested"

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]

  local local_email new_url
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  [ "$local_email" = "john@personal.com" ]
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
}

@test "apply <id> fails when account does not exist" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "nonexistent"
  [ "$status" -ne 0 ]
  [[ "$output" == *"error: Account 'nonexistent' not found"* ]]
  [[ "$output" == *"hint: run 'gas list' to see the available accounts"* ]]

  # Local config should not have been touched.
  local local_email
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$local_email" = "initial@example.com" ]
}

@test "apply <id> fails when not in a git repository" {
  create_test_state
  save_state
  setup_apply_command

  mkdir -p "$HOME/not-a-repo"
  cd "$HOME/not-a-repo"

  run apply_to_current_repo "personal"
  [ "$status" -ne 0 ]
  [[ "$output" == *"error: Not in a git repository"* ]]
  [[ "$output" == *"hint: run this command from inside the repository"* ]]
}

@test "apply --dry-run <id> previews without changing remotes or identity (issue #179)" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  run cmd_apply --dry-run "personal"
  [ "$status" -eq 0 ]

  # AC1: the dry-run preview is printed for every mutation the per-repo
  # path would make — the ssh-config refresh, the local identity and the
  # origin rewrite.
  [[ "$output" == *"[dry-run]"* ]]
  [[ "$output" == *"Would refresh"* ]]
  [[ "$output" == *"Would set local Git identity: John Doe <john@personal.com>"* ]]
  [[ "$output" == *"Would rewrite remote"* ]]
  [[ "$output" == *"Old: git@github.com:user/repo.git"* ]]
  [[ "$output" == *"New: git@gh-personal:user/repo.git"* ]]

  # AC1: the repository's remotes and local identity are untouched, and the
  # ssh-config refresh was previewed, not performed.
  local new_url local_email
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$new_url" = "git@github.com:user/repo.git" ]
  [ "$local_email" = "initial@example.com" ]
  [ ! -f "$HOME/.ssh/config" ]
}

@test "apply_to_current_repo previews when GAS_DRY_RUN is set (issue #179)" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  GAS_DRY_RUN=true run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[dry-run]"* ]]

  local new_url local_email
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$new_url" = "git@github.com:user/repo.git" ]
  [ "$local_email" = "initial@example.com" ]
}

@test "apply --dry-run <id> previews an HTTPS origin conversion without changing it (issue #179)" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "https://github.com/user/repo.git"
  cd "$HOME/some/repo"

  run cmd_apply --dry-run "personal"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would convert HTTPS to SSH"* ]]
  [[ "$output" == *"New: git@gh-personal:user/repo.git"* ]]

  local new_url
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  [ "$new_url" = "https://github.com/user/repo.git" ]
}

@test "apply --dry-run <id> previews a stale-alias rewrite without changing anything (issue #179)" {
  create_test_state
  save_state
  setup_apply_command

  # gh-old maps to github.com and stays rewritable; gh-personal is deliberately
  # absent so the ssh-config refresh would fire on a real apply.
  mkdir -p "$HOME/.ssh"
  cat > "$SSH_CONFIG" <<'SSHEOF'
Host gh-old
  HostName github.com
  User git
SSHEOF

  setup_test_repo "$HOME/some/repo" "git@gh-old:owner/repo.git"
  cd "$HOME/some/repo"

  run cmd_apply --dry-run "personal"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would normalize origin remote to git@github.com:owner/repo.git"* ]]
  [[ "$output" == *"Would rewrite stale alias remote"* ]]
  [[ "$output" == *"New: git@gh-personal:owner/repo.git"* ]]

  local new_url local_email
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$new_url" = "git@gh-old:owner/repo.git" ]
  [ "$local_email" = "initial@example.com" ]
  # The previewed ssh-config refresh left the file byte-identical.
  [ "$(cat "$SSH_CONFIG")" = "$(printf 'Host gh-old\n  HostName github.com\n  User git')" ]
}

@test "apply --dry-run <id> previews an ssh:// stale-alias rewrite without changing anything (issue #179)" {
  create_test_state
  save_state
  setup_apply_command

  # gh-old maps to github.com and stays rewritable; gh-personal is deliberately
  # absent so the ssh-config refresh would fire on a real apply.
  mkdir -p "$HOME/.ssh"
  cat > "$SSH_CONFIG" <<'SSHEOF'
Host gh-old
  HostName github.com
  User git
SSHEOF

  setup_test_repo "$HOME/some/repo" "ssh://git@gh-old/owner/repo.git"
  cd "$HOME/some/repo"

  run cmd_apply --dry-run "personal"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Would normalize origin remote to git@github.com:owner/repo.git"* ]]
  [[ "$output" == *"Would rewrite stale ssh:// alias remote"* ]]

  local new_url local_email
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$new_url" = "ssh://git@gh-old/owner/repo.git" ]
  [ "$local_email" = "initial@example.com" ]
}

@test "apply <id> leaves non-github remotes unchanged" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@gitlab.com:user/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]

  local new_url
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  [ "$new_url" = "git@gitlab.com:user/repo.git" ]
}

@test "apply accepts ssh_alias instead of account id" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  # 'gh-personal' is the ssh_alias of the 'personal' account
  run apply_to_current_repo "gh-personal"
  [ "$status" -eq 0 ]

  local new_url local_email
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
  [ "$local_email" = "john@personal.com" ]
}

@test "cmd_apply <id> dispatches to the per-repo branch" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  run cmd_apply "personal"
  [ "$status" -eq 0 ]

  local new_url
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
}

@test "cmd_apply <ssh_alias> dispatches and resolves the account" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  # The documented invocation: pass the SSH alias instead of the id
  run cmd_apply "gh-personal"
  [ "$status" -eq 0 ]

  local new_url local_email
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
  [ "$local_email" = "john@personal.com" ]
}

@test "apply <id> switches an already-aliased remote to a different alias" {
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
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@gh-personal:user/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "work"
  [ "$status" -eq 0 ]

  local new_url local_email
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$new_url" = "git@gh-work:user/repo.git" ]
  [ "$local_email" = "john@work.com" ]
}

setup_ssh_keygen_mock() {
  export SSH_KEYGEN_ARGS_FILE="$HOME/ssh-keygen-args"
  rm -f "$SSH_KEYGEN_ARGS_FILE"
  ssh-keygen() {
    local prev="" n="__UNSET__" f=""
    local a
    for a in "$@"; do
      if [[ "$prev" == "-N" ]]; then
        n="$a"
      fi
      if [[ "$prev" == "-f" ]]; then
        f="$a"
      fi
      prev="$a"
    done
    echo "N=[$n]" >> "$SSH_KEYGEN_ARGS_FILE"
    echo "SSH_ASKPASS=[${SSH_ASKPASS:-__UNSET__}]" >> "$SSH_KEYGEN_ARGS_FILE"
    if [[ -n "$f" ]]; then
      mkdir -p "$(dirname "$f")"
      echo "PRIVATE" > "$f"
      chmod 600 "$f"
      echo "ssh-ed25519 FAKE $f" > "$f.pub"
    fi
    return 0
  }
  export -f ssh-keygen
}

# Spy on ssh-keygen via a PATH stub that logs its exact argv — the same bytes
# ps(1) and /proc/<pid>/cmdline would show — before delegating to the real
# binary. Mirrors the repo's instrument-then-delegate pattern (setup_find_stub,
# setup_jq_stub in test_helper.bash). Used by the issue #104 fixture test to
# prove the passphrase never enters ssh-keygen's argv. Exports REAL_SSH_KEYGEN
# so the test can bypass the stub for its own verification calls.
setup_ssh_keygen_spy() {
  unset -f ssh-keygen 2>/dev/null || true
  STUB_BIN="$TEST_TEMP_DIR/stubbin"
  SSH_KEYGEN_ARGV_LOG="$TEST_TEMP_DIR/ssh-keygen-argv.log"
  rm -f "$SSH_KEYGEN_ARGV_LOG"
  mkdir -p "$STUB_BIN"
  local real_ssh_keygen
  real_ssh_keygen="$(command -v ssh-keygen)"
  REAL_SSH_KEYGEN="$real_ssh_keygen"
  cat > "$STUB_BIN/ssh-keygen" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$@" >> "$SSH_KEYGEN_ARGV_LOG"
exec "$real_ssh_keygen" "\$@"
EOF
  chmod +x "$STUB_BIN/ssh-keygen"
  export PATH="$STUB_BIN:$PATH"
}

@test "ensure_ssh_key generates encrypted key when GAS_SSH_PASSPHRASE is set" {
  create_test_state
  export GAS_SSH_PASSPHRASE="s3cr3t-pass"
  unset GAS_NO_PASSPHRASE || true
  setup_ssh_keygen_mock

  local account
  account=$(get_account "personal")

  run ensure_ssh_key "$account"
  [ "$status" -eq 0 ]
  [[ "$output" == *"encrypted"* ]]
  # Issue #104: the passphrase must not reach ssh-keygen through -N (argv).
  # A bare `! grep` is exempt from bats' failure detection (bash exempts `!`
  # from the ERR trap), so route the negative assertion through `run` + `[ ]`.
  # (`run` clobbers $output/$status, so the output check above comes first.)
  run grep -qF "s3cr3t-pass" "$SSH_KEYGEN_ARGS_FILE"
  [ "$status" -ne 0 ]
  # ...it is delivered through the SSH_ASKPASS helper instead (a real path,
  # not __UNSET__).
  grep -q "SSH_ASKPASS=\[/" "$SSH_KEYGEN_ARGS_FILE"
}

@test "ensure_ssh_key feeds the passphrase via SSH_ASKPASS, never argv (issue #104)" {
  create_test_state
  export GAS_SSH_PASSPHRASE="FixtureSecret123"
  unset GAS_NO_PASSPHRASE || true
  setup_ssh_keygen_spy

  local account
  account=$(get_account "personal")

  run ensure_ssh_key "$account"
  [ "$status" -eq 0 ]

  # A real key was generated at the account's configured path.
  local key_path="$HOME/.ssh/id_personal"
  [ -f "$key_path" ]

  # The passphrase never appeared in ssh-keygen's argv (what ps(1) and
  # /proc/<pid>/cmdline expose): the spy logged every argument the real
  # binary received, and neither the secret nor a -N flag is among them.
  # Negative assertions go through `run` + a `[ ]` status check — a bare
  # `! cmd` is exempt from bats' failure detection (bash exempts `!` from the
  # ERR trap), so it would never fail the test.
  [ -f "$SSH_KEYGEN_ARGV_LOG" ]
  run grep -qF "FixtureSecret123" "$SSH_KEYGEN_ARGV_LOG"
  [ "$status" -ne 0 ]
  run grep -qx -- "-N" "$SSH_KEYGEN_ARGV_LOG"
  [ "$status" -ne 0 ]

  # The real key is nonetheless encrypted with that passphrase — the
  # SSH_ASKPASS helper delivered it without it ever entering argv.
  run "$REAL_SSH_KEYGEN" -y -P "FixtureSecret123" -f "$key_path"
  [ "$status" -eq 0 ]
}

@test "ensure_ssh_key generates unencrypted key only with explicit --no-passphrase" {
  create_test_state
  unset GAS_SSH_PASSPHRASE || true
  setup_ssh_keygen_mock

  local account
  account=$(get_account "personal")

  # Issue #110: the opt-out is the GAS_NO_PASSPHRASE named global (set once in
  # cmd_apply by --no-passphrase), not a positional string arg.
  GAS_NO_PASSPHRASE=true run ensure_ssh_key "$account"
  [ "$status" -eq 0 ]
  grep -q "N=\[\]" "$SSH_KEYGEN_ARGS_FILE"
  [[ "$output" == *"NENCRYPTED"* ]]
}

@test "ensure_ssh_key refuses unencrypted key without explicit opt-out when non-interactive" {
  create_test_state
  unset GAS_SSH_PASSPHRASE || true
  unset GAS_NO_PASSPHRASE || true
  setup_ssh_keygen_mock

  local account
  account=$(get_account "personal")

  run ensure_ssh_key "$account"
  [ "$status" -ne 0 ]
  [[ "$output" == *"--no-passphrase"* ]]
  [ ! -f "$SSH_KEYGEN_ARGS_FILE" ]
}

@test "ensure_ssh_key aborts when the askpass helper cannot be created (issue #158)" {
  create_test_state
  export GAS_SSH_PASSPHRASE="s3cr3t-pass"
  unset GAS_NO_PASSPHRASE || true
  setup_ssh_keygen_mock

  local account
  account=$(get_account "personal")

  # A mktemp stub that fails, installed inside the test body: test_helper's
  # setup() already ran mktemp -d for this test, and bats' plain `run`
  # (merged mode) captures output via command substitution and never calls
  # mktemp, so the stub can only hit the askpass helper creation. Mirrors
  # the failbin precedent in the apply failure-path test below.
  mkdir -p "$TEST_TEMP_DIR/failbin"
  cat > "$TEST_TEMP_DIR/failbin/mktemp" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$TEST_TEMP_DIR/failbin/mktemp"
  export PATH="$TEST_TEMP_DIR/failbin:$PATH"

  run ensure_ssh_key "$account"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Could not create a temporary askpass helper. Aborting."* ]]
  # The abort happens before keygen: the mock never ran, so no key exists.
  [ ! -f "$SSH_KEYGEN_ARGS_FILE" ]
  [ ! -f "$HOME/.ssh/id_personal" ]
}

@test "ensure_ssh_key removes the askpass helper and aborts when ssh-keygen fails (issue #158)" {
  create_test_state
  export GAS_SSH_PASSPHRASE="s3cr3t-pass"
  unset GAS_NO_PASSPHRASE || true

  local account
  account=$(get_account "personal")

  # TMPDIR points at a test-controlled directory so the helper-cleanup
  # assertion is hermetic: the helper is created there and must be gone
  # after the abort.
  export TMPDIR="$TEST_TEMP_DIR/askpass-tmp"
  mkdir -p "$TMPDIR"

  # An ssh-keygen stub that fails, installed inside the test body. No
  # setup_ssh_keygen_mock here — its exported function would shadow the
  # PATH stub. Mirrors the setup_ssh_keygen_spy PATH-stub pattern.
  mkdir -p "$TEST_TEMP_DIR/failbin"
  cat > "$TEST_TEMP_DIR/failbin/ssh-keygen" <<'EOF'
#!/usr/bin/env bash
exit 3
EOF
  chmod +x "$TEST_TEMP_DIR/failbin/ssh-keygen"
  export PATH="$TEST_TEMP_DIR/failbin:$PATH"

  run ensure_ssh_key "$account"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ssh-keygen failed (exit 3) for account 'personal'. Aborting."* ]]
  # The errexit guard captured the failure and the helper was removed on
  # the error path — no gas-askpass.* file may remain in TMPDIR.
  local leftover
  leftover=$(find "$TMPDIR" -name 'gas-askpass.*' -print)
  [ -z "$leftover" ]
  # No key was generated.
  [ ! -f "$HOME/.ssh/id_personal" ]
}

@test "apply <id> converts ssh:// origin to SSH alias" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "ssh://git@github.com/user/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]

  local new_url
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
}

@test "apply <id> normalizes an ssh:// aliased remote to the target alias" {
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
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "ssh://git@gh-personal/user/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "work"
  [ "$status" -eq 0 ]

  local new_url local_email
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$new_url" = "git@gh-work:user/repo.git" ]
  [ "$local_email" = "john@work.com" ]
}

@test "apply <id> is idempotent when run twice" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]

  local new_url local_email
  new_url=$(git -C "$HOME/some/repo" remote get-url origin)
  local_email=$(git -C "$HOME/some/repo" config --local --get user.email)
  [ "$new_url" = "git@gh-personal:user/repo.git" ]
  [ "$local_email" = "john@personal.com" ]
}

@test "apply + audit --fix performs one workspace walk on a 50-repo fixture (F-PERF-002)" {
  create_test_state
  save_state
  setup_apply_command
  source "$PROJECT_ROOT/lib/commands/audit.sh"
  setup_find_stub

  # 50 repositories inside the single configured workspace.
  local ws="$HOME/workspace/personal"
  local i
  for i in $(seq 1 50); do
    setup_test_repo "$ws/repo$i" "git@github.com:user/repo$i.git"
  done
  cd "$HOME"

  # ensure_ssh_key skips generation (and its prompt) when the file exists.
  touch "$HOME/.ssh/id_personal"

  PATH="$STUB_BIN:$PATH" run cmd_apply
  [ "$status" -eq 0 ]

  # audit --fix reports (and fixes) the initial email mismatches -> exit 1.
  PATH="$STUB_BIN:$PATH" run cmd_audit --fix
  [ "$status" -eq 1 ]
  [[ "$output" == *"Fixed "*" issues"* ]]

  # One find(1) invocation total: apply's walk is reused by audit --fix.
  [ "$(find_call_count)" -eq 1 ]
}

# --- Non-interactive safety (issue #29) ---
# Since #47, key generation non-interactively requires an explicit
# unencrypted-key opt-out — GAS_NO_PASSPHRASE=true is the test hook.

@test "ensure_ssh_key </dev/null> generates the key and returns 0 without pausing" {
  create_test_state
  export GAS_NO_PASSPHRASE=true
  local account
  account=$(get_account_by_index 0)

  run ensure_ssh_key "$account" </dev/null
  [ "$status" -eq 0 ]
  [ -f "$HOME/.ssh/id_personal" ]
  [[ "$output" != *"Press Enter"* ]]
}

@test "ensure_ssh_key does not block on a held-open non-TTY stdin" {
  create_test_state
  export GAS_NO_PASSPHRASE=true
  local account
  account=$(get_account_by_index 0)

  run assert_completes_within 15 ensure_ssh_key "$account" < <(sleep 30)
  [ "$status" -eq 0 ]
}

@test "cmd_apply </dev/null> completes a full system apply without prompting" {
  create_test_state
  export GAS_NO_PASSPHRASE=true
  save_state
  setup_apply_command

  run cmd_apply </dev/null
  [ "$status" -eq 0 ]
  # A missing key was generated without the interactive pause
  [ -f "$HOME/.ssh/id_personal" ]
  [[ "$output" != *"Press Enter"* ]]
  [[ "$output" == *"Non-interactive mode"* ]]
  [[ "$output" == *"Configuration applied successfully"* ]]
}

@test "cmd_apply does not block on a held-open non-TTY stdin" {
  create_test_state
  export GAS_NO_PASSPHRASE=true
  save_state
  setup_apply_command

  run assert_completes_within 15 cmd_apply < <(sleep 30)
  [ "$status" -eq 0 ]
}

@test "cmd_apply --no-prompt completes without the confirmation pause" {
  create_test_state
  export GAS_NO_PASSPHRASE=true
  save_state
  setup_apply_command

  run cmd_apply --no-prompt
  [ "$status" -eq 0 ]
  [[ "$output" != *"Press Enter"* ]]
  [[ "$output" == *"Configuration applied successfully"* ]]
}

@test "cmd_apply --yes completes without the confirmation pause" {
  create_test_state
  export GAS_NO_PASSPHRASE=true
  save_state
  setup_apply_command

  run cmd_apply --yes
  [ "$status" -eq 0 ]
  [[ "$output" != *"Press Enter"* ]]
  [[ "$output" == *"Configuration applied successfully"* ]]
}

@test "cmd_apply accepts flags around the positional account key" {
  create_test_state
  save_state
  setup_apply_command

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  run cmd_apply --yes "personal"
  [ "$status" -eq 0 ]
  [ "$(git -C "$HOME/some/repo" config --local --get user.email)" = "john@personal.com" ]

  run cmd_apply "personal" --no-prompt
  [ "$status" -eq 0 ]
}

@test "cmd_apply rejects unknown options and extra arguments" {
  create_test_state
  save_state
  setup_apply_command

  run cmd_apply --bogus
  [ "$status" -ne 0 ]
  [[ "$output" == *"Unknown option"* ]]

  run cmd_apply one two
  [ "$status" -ne 0 ]
  [[ "$output" == *"Unexpected extra argument"* ]]
}

@test "cmd_apply --help prints usage and exits 0 without applying (issue #185)" {
  create_test_state
  save_state
  setup_apply_command
  # Exported like the neighboring full-apply tests, so a regression past the
  # early return fails on the assertions below instead of pausing on a key
  # passphrase prompt.
  export GAS_NO_PASSPHRASE=true
  # test_helper.bash does not source lib/cli/help.sh; without it show_help is
  # undefined here and only the usage-text assertion pins the help path.
  source "$PROJECT_ROOT/lib/cli/help.sh"

  run cmd_apply --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"USAGE:"* ]]
  [[ "$output" != *"Configuration applied successfully"* ]]
  [ ! -e "$HOME/.ssh/config" ]

  run cmd_apply -h
  [ "$status" -eq 0 ]
  [[ "$output" == *"USAGE:"* ]]
  [[ "$output" != *"Configuration applied successfully"* ]]
  [ ! -e "$HOME/.ssh/config" ]
}

@test "apply --help prints apply's own usage before init (issue #214)" {
  run_gas apply --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas apply [id|alias] [options]"* ]]
  [[ "$output" != *"COMMANDS:"* ]]
}

@test "apply usage errors exit 2, and the first bad argument or --help wins (issue #214)" {
  run_gas apply -x
  assert_usage_error apply "Unknown option for 'apply': -x"
  run_gas apply one two
  assert_usage_error apply "Unexpected extra argument for 'apply': two"
  run_gas apply "" two
  assert_usage_error apply "Unexpected extra argument for 'apply': two"
  run_gas apply --bogus --help
  assert_usage_error apply "Unknown option for 'apply': --bogus"

  run_gas apply --help --bogus
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas apply [id|alias] [options]"* ]]
}

@test "apply with an empty account is a usage error and writes nothing (issue #214)" {
  create_test_state
  save_state
  # Without the check the run would be a complete system-wide apply.
  export GAS_NO_PASSPHRASE=true

  run_gas apply ""
  assert_usage_error apply "Empty account for 'apply'"
  run_gas apply --yes ""
  assert_usage_error apply "Empty account for 'apply'"
  [ ! -e "$HOME/.ssh/config" ]
  [ ! -e "$HOME/.ssh/id_personal" ]
  [ ! -e "$HOME/.gitconfig" ]

  run_gas apply --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Configuration applied successfully"* ]]
}

# --- Issue #70 criterion 4 (AC70-4): final summary lists removed entries ---

@test "cmd_apply summary lists removed aliases and workspaces (issue #70 AC4)" {
  create_test_state
  save_state
  setup_apply_command
  export GAS_NO_PASSPHRASE=true

  mkdir -p "$HOME/.ssh"
  cat > "$SSH_CONFIG" <<SSHEOF
$MARKER_START
Host gh-personal
  HostName github.com
Host gh-stale
  HostName github.com
$MARKER_END
SSHEOF
  cat > "$GIT_CONFIG" <<GITEOF
$MARKER_START
[includeIf "gitdir:$HOME/workspace/stale/"]
  path = $HOME/.gitconfig-personal
$MARKER_END
GITEOF

  run cmd_apply --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Removed SSH aliases"* ]]
  [[ "$output" == *"gh-stale"* ]]
  [[ "$output" == *"Removed workspaces"* ]]
  [[ "$output" == *"$HOME/workspace/stale"* ]]
}

# apply_summary — print_summary apply for two accounts, on a terminal when
# GAS_TTY_1=true.
apply_summary() {
  STATE_JSON='{"accounts": [{"ssh_alias": "gh-one"}, {"ssh_alias": "gh-two"}]}'
  print_summary apply 2
}

@test "apply draws its summary as a box, with the commands to copy under it (issue #220)" {
  setup_apply_command
  GAS_GIT_BLOCK_KEPT=true
  GAS_REMOVED_SSH_ALIASES="gh-stale"
  GAS_REMOVED_GIT_WORKSPACES="$HOME/workspace/stale"

  # The probe style_init caches when stdout is a terminal.
  GAS_TTY_1=true NO_COLOR=1 TERM=xterm LC_ALL=C COLUMNS=160 run apply_summary
  [ "$status" -eq 0 ]
  [[ "$output" == *"+-[Summary]-"* ]]
  [[ "$output" == *"| SSH config updated with 2 host alias(es) "*"|"* ]]
  [[ "$output" == *"| Git includeIf block kept: existing managed block preserved "*"|"* ]]
  [[ "$output" == *"| Pre-commit hook installed at $HOOKS_DIR/pre-commit "*"|"* ]]
  [[ "$output" == *"+-[Removed SSH aliases no longer in config.json]-"*"| - gh-stale "* ]]
  [[ "$output" == *"+-[Removed workspaces no longer in config.json]-"*"| - $HOME/workspace/stale "* ]]
  [[ "$output" == *$'+\n\nTest SSH connections with:\n  ssh -T git@gh-one\n  ssh -T git@gh-two'* ]]

  # A narrow box wraps a long path and never cuts it.
  local wrapped
  GAS_TTY_1=true NO_COLOR=1 TERM=xterm LC_ALL=C COLUMNS=40 run apply_summary
  [ "$status" -eq 0 ]
  wrapped="$(tr -d ' |\n' <<< "$output")"
  [[ "$wrapped" == *"Pre-commithookinstalledat$HOOKS_DIR/pre-commit"* ]]
}

@test "apply <id> summarizes the repository in a box (issue #220)" {
  create_test_state
  save_state
  setup_apply_command
  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"

  GAS_TTY_1=true NO_COLOR=1 TERM=xterm LC_ALL=C COLUMNS=160 run cmd_apply personal
  [ "$status" -eq 0 ]
  [[ "$output" == *"Applied 'personal' to $HOME/some/repo"* ]]
  [[ "$output" == *"+-[Summary]-"* ]]
  [[ "$output" == *"| SSH alias: gh-personal "*"|"* ]]
  [[ "$output" == *"| Git identity: John Doe <john@personal.com> "*"|"* ]]
  [[ "$output" == *$'\n  git -C "'"$HOME/some/repo"$'" remote get-url origin\n'* ]]

  # A preview changed nothing, so it has nothing to summarize.
  GAS_TTY_1=true NO_COLOR=1 TERM=xterm LC_ALL=C COLUMNS=160 run cmd_apply personal --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" != *"[Summary]"* ]]
}

@test "apply <id> leaves a dotless non-GitHub alias remote unchanged (issue #71 criterion 4)" {
  create_test_state
  save_state
  setup_apply_command

  # git@gitlab: is dotless, but ~/.ssh/config maps it to a non-GitHub
  # HostName — a deliberately configured non-GitHub host, never rewritten.
  mkdir -p "$HOME/.ssh"
  cat > "$SSH_CONFIG" <<'SSHEOF'
Host gitlab
  HostName gitlab.example.com
  User git
SSHEOF

  setup_test_repo "$HOME/some/repo" "git@gitlab:org/repo.git"
  cd "$HOME/some/repo"

  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]
  [ "$(git -C "$HOME/some/repo" remote get-url origin)" = "git@gitlab:org/repo.git" ]
}

@test "apply <id> leaves an internal git@git: remote untouched while rewriting a github.com alias remote (issue #107 AC1)" {
  create_test_state
  save_state
  setup_apply_command

  # gh-personal is pre-declared so apply does not regenerate ~/.ssh/config;
  # gh-old maps to github.com and stays rewritable.
  mkdir -p "$HOME/.ssh"
  cat > "$SSH_CONFIG" <<'SSHEOF'
Host gh-personal
  HostName github.com
  User git

Host gh-old
  HostName github.com
  User git
SSHEOF

  # Internal host: dotless, not a configured alias, no Host entry of its own —
  # resolved via internal DNS/search domains, never rewritten (issue #107).
  setup_test_repo "$HOME/some/internal" "git@git:org/repo.git"
  # GitHub alias remote: ~/.ssh/config maps gh-old to github.com.
  setup_test_repo "$HOME/some/aliased" "git@gh-old:owner/repo.git"

  cd "$HOME/some/internal"
  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]
  [ "$(git -C "$HOME/some/internal" remote get-url origin)" = "git@git:org/repo.git" ]

  cd "$HOME/some/aliased"
  run apply_to_current_repo "personal"
  [ "$status" -eq 0 ]
  [ "$(git -C "$HOME/some/aliased" remote get-url origin)" = "git@gh-personal:owner/repo.git" ]
}

@test "cmd_apply --yes keeps a pre-existing different global hooksPath without prompting (issue #73)" {
  create_test_state
  save_state
  setup_apply_command
  export GAS_NO_PASSPHRASE=true

  git config --global core.hooksPath "/some/other/path"

  run cmd_apply --yes </dev/null
  [ "$status" -eq 0 ]
  # --yes must never pause for confirmation: the pre-existing value is kept
  [ "$(git config --global core.hooksPath)" = "/some/other/path" ]
  [[ "$output" != *"Replace it with"* ]]
}

# --- U1: GAS_REMOVED_* collectors must be safe under set -u on the
# --- 'apply <id|alias>' path (Bash 3.2: += on an unset var is an unbound error) ---

@test "apply <id> with a stale managed block survives set -u with GAS_REMOVED_* unset (U1)" {
  create_test_state
  save_state
  setup_apply_command

  # Stale managed blocks: an SSH alias and a gitdir workspace not in config.json.
  # gh-personal is absent from the SSH block so apply_to_current_repo refreshes it.
  mkdir -p "$HOME/.ssh"
  cat > "$SSH_CONFIG" <<SSHEOF
$MARKER_START
Host gh-stale
  HostName github.com
$MARKER_END
SSHEOF
  cat > "$GIT_CONFIG" <<GITEOF
$MARKER_START
[includeIf "gitdir:$HOME/workspace/stale/"]
  path = $HOME/.gitconfig-personal
$MARKER_END
GITEOF

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"

  run bash -c '
    set -u
    source "'"$PROJECT_ROOT"'/lib/core/constants.sh"
    source "'"$PROJECT_ROOT"'/lib/core/logger.sh"
    source "'"$PROJECT_ROOT"'/lib/core/utils.sh"
    source "'"$PROJECT_ROOT"'/lib/state/state.sh"
    source "'"$PROJECT_ROOT"'/lib/state/account.sh"
    source "'"$PROJECT_ROOT"'/lib/generators/ssh_config.sh"
    source "'"$PROJECT_ROOT"'/lib/generators/git_config.sh"
    source "'"$PROJECT_ROOT"'/lib/generators/hooks.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/ssh.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/git.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/hooks.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/remotes.sh"
    source "'"$PROJECT_ROOT"'/lib/commands/apply.sh"
    unset GAS_REMOVED_SSH_ALIASES GAS_REMOVED_GIT_WORKSPACES
    load_state
    cd "'"$HOME"'/some/repo"
    apply_to_current_repo "personal"
    GAS_NO_PROMPT=true apply_git_config
    echo "COLLECTED_SSH=[$GAS_REMOVED_SSH_ALIASES]"
    echo "COLLECTED_WS=[$GAS_REMOVED_GIT_WORKSPACES]"
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *"unbound variable"* ]]
  # The stale entries were detected and recorded despite the vars being unset
  [[ "$output" == *"COLLECTED_SSH=[gh-stale"* ]]
  [[ "$output" == *"COLLECTED_WS=[$HOME/workspace/stale"* ]]
}

@test "remove_managed_* initialize their collectors with the set -u :- guard (U1, Bash 3.2 safe)" {
  # The host bash (5.x) tolerates += on an unset var, so pin the
  # version-independent guard form in the source directly.
  grep -q 'GAS_REMOVED_SSH_ALIASES="${GAS_REMOVED_SSH_ALIASES:-}"' \
    "$PROJECT_ROOT/lib/applicators/ssh.sh"
  grep -q 'GAS_REMOVED_GIT_WORKSPACES="${GAS_REMOVED_GIT_WORKSPACES:-}"' \
    "$PROJECT_ROOT/lib/applicators/git.sh"

  # And functionally: with both vars unset under set -u, the removal path
  # must define them (no unbound abort) and record the stale entries.
  create_test_state
  save_state
  mkdir -p "$HOME/.ssh"
  cat > "$SSH_CONFIG" <<SSHEOF
$MARKER_START
Host gh-stale
  HostName github.com
$MARKER_END
SSHEOF

  run bash -c '
    set -u
    source "'"$PROJECT_ROOT"'/lib/core/constants.sh"
    source "'"$PROJECT_ROOT"'/lib/core/logger.sh"
    source "'"$PROJECT_ROOT"'/lib/core/utils.sh"
    source "'"$PROJECT_ROOT"'/lib/state/state.sh"
    source "'"$PROJECT_ROOT"'/lib/state/account.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/ssh.sh"
    unset GAS_REMOVED_SSH_ALIASES
    load_state
    GAS_NO_PROMPT=true remove_managed_ssh_config
    echo "AFTER=[$GAS_REMOVED_SSH_ALIASES]"
  '
  [ "$status" -eq 0 ]
  [[ "$output" != *"unbound variable"* ]]
  [[ "$output" == *"AFTER=[gh-stale"* ]]
}

@test "cmd_apply backs up configs owner-only via create_backup, no .bak beside them (issue #105)" {
  create_test_state
  save_state
  setup_apply_command
  export GAS_NO_PASSPHRASE=true

  # Pre-existing managed blocks so both remove paths take their pre-remove backup
  mkdir -p "$HOME/.ssh"
  cat > "$SSH_CONFIG" <<SSHEOF
$MARKER_START
Host gh-stale
  HostName github.com
$MARKER_END
SSHEOF
  cat > "$GIT_CONFIG" <<GITEOF
$MARKER_START
[includeIf "gitdir:$HOME/workspace/stale/"]
  path = $HOME/.gitconfig-stale
$MARKER_END
GITEOF
  chmod 644 "$SSH_CONFIG" "$GIT_CONFIG"

  run cmd_apply --yes
  [ "$status" -eq 0 ]

  # No raw .bak copies beside the configs
  [ ! -e "$SSH_CONFIG.bak" ]
  [ ! -e "$GIT_CONFIG.bak" ]

  # Every backup file under BACKUP_DIR is owner-only 0600 (AC1 stat check)
  local f count=0 bad=0
  while IFS= read -r f; do
    [ "$(file_mode "$f")" = "600" ] || bad=1
    count=$((count + 1))
  done < <(find "$BACKUP_DIR" -type f)
  [ "$bad" -eq 0 ]
  [ "$count" -ge 2 ]

  # Both config copies exist under BACKUP_DIR
  [ -n "$(find "$BACKUP_DIR" -name gitconfig -type f | head -1)" ]
  [ -n "$(find "$BACKUP_DIR" -name ssh_config -type f | head -1)" ]
}

@test "cmd_apply removes legacy world-readable .bak copies beside the configs (issue #160 AC1)" {
  create_test_state
  save_state
  setup_apply_command
  export GAS_NO_PASSPHRASE=true

  # A machine upgraded from a pre-#159 version: raw world-readable copies
  # beside the configs, outside BACKUP_DIR so prune_backups never rotated them.
  mkdir -p "$HOME/.ssh"
  echo "Host gh-stale" > "$SSH_CONFIG"
  printf '[user]\n\temail = stale@example.com\n' > "$GIT_CONFIG"
  cp "$SSH_CONFIG" "$SSH_CONFIG.bak"
  cp "$GIT_CONFIG" "$GIT_CONFIG.bak"
  chmod 644 "$SSH_CONFIG.bak" "$GIT_CONFIG.bak"

  run cmd_apply --yes
  [ "$status" -eq 0 ]

  # AC1: no world-readable config copy remains next to the config files.
  [ ! -e "$SSH_CONFIG.bak" ]
  [ ! -e "$GIT_CONFIG.bak" ]
  # The configs themselves survive the apply run.
  [ -f "$SSH_CONFIG" ]
  [ -f "$GIT_CONFIG" ]
}

@test "cmd_apply <id> removes legacy world-readable .bak copies too (issue #160 AC1)" {
  create_test_state
  save_state
  setup_apply_command
  export GAS_NO_PASSPHRASE=true

  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  cd "$HOME/some/repo"

  echo "Host gh-stale" > "$SSH_CONFIG"
  printf '[user]\n\temail = stale@example.com\n' > "$GIT_CONFIG"
  cp "$SSH_CONFIG" "$SSH_CONFIG.bak"
  cp "$GIT_CONFIG" "$GIT_CONFIG.bak"
  chmod 644 "$SSH_CONFIG.bak" "$GIT_CONFIG.bak"

  run cmd_apply --yes "personal"
  [ "$status" -eq 0 ]

  # AC1 on the per-repo apply path as well.
  [ ! -e "$SSH_CONFIG.bak" ]
  [ ! -e "$GIT_CONFIG.bak" ]
}

setup_atomic_rename_failure_fixture() {
  create_test_state
  save_state

  # Pre-existing managed blocks with unmanaged content in both configs
  mkdir -p "$HOME/.ssh"
  cat > "$SSH_CONFIG" <<SSHEOF
Host existing-host
  HostName example.com

$MARKER_START
Host gh-stale
  HostName github.com
$MARKER_END
SSHEOF
  cat > "$GIT_CONFIG" <<GITEOF
[user]
  name = Existing User

$MARKER_START
[includeIf "gitdir:$HOME/workspace/stale/"]
  path = $HOME/.gitconfig-stale
$MARKER_END
GITEOF
  cp "$SSH_CONFIG" "$TEST_TEMP_DIR/ssh.before"
  cp "$GIT_CONFIG" "$TEST_TEMP_DIR/git.before"

  # Log the failed rename so each applicator test proves its own path ran.
  export MV_CALL_LOG="$TEST_TEMP_DIR/mv.calls"
  : > "$MV_CALL_LOG"
  mkdir -p "$TEST_TEMP_DIR/failbin"
  cat > "$TEST_TEMP_DIR/failbin/mv" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$MV_CALL_LOG"
exit 1
EOF
  chmod +x "$TEST_TEMP_DIR/failbin/mv"
}

@test "apply_ssh_config keeps the previous managed block when the rename fails (issue #106)" {
  setup_atomic_rename_failure_fixture

  # Real entry-point semantics: set -e propagates this applicator's failure.
  run bash -c '
    set -e
    export PATH="'"$TEST_TEMP_DIR"'/failbin:$PATH"
    source "'"$PROJECT_ROOT"'/lib/core/constants.sh"
    source "'"$PROJECT_ROOT"'/lib/core/logger.sh"
    source "'"$PROJECT_ROOT"'/lib/core/utils.sh"
    source "'"$PROJECT_ROOT"'/lib/state/state.sh"
    source "'"$PROJECT_ROOT"'/lib/state/account.sh"
    source "'"$PROJECT_ROOT"'/lib/generators/ssh_config.sh"
    source "'"$PROJECT_ROOT"'/lib/generators/git_config.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/ssh.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/git.sh"
    load_state
    GAS_NO_PROMPT=true apply_ssh_config
  '
  [ "$status" -ne 0 ]
  [[ "$output" == *"Could not rename the temp file over $SSH_CONFIG"* ]]
  grep -qF "$SSH_CONFIG" "$MV_CALL_LOG"
  cmp -s "$TEST_TEMP_DIR/ssh.before" "$SSH_CONFIG"
  # The failed SSH rewrite must not touch the Git config either; the
  # pre-split combined fixture (issue #106) pinned both configs byte-identical.
  cmp -s "$TEST_TEMP_DIR/git.before" "$GIT_CONFIG"
  run find "$HOME/.ssh" -maxdepth 1 -name '.gas-managed.*' -print
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "apply_git_config keeps the previous managed block when the rename fails (issue #167 AC1)" {
  setup_atomic_rename_failure_fixture

  # Run Git independently: the SSH failure must not abort before this path.
  run bash -c '
    set -e
    export PATH="'"$TEST_TEMP_DIR"'/failbin:$PATH"
    source "'"$PROJECT_ROOT"'/lib/core/constants.sh"
    source "'"$PROJECT_ROOT"'/lib/core/logger.sh"
    source "'"$PROJECT_ROOT"'/lib/core/utils.sh"
    source "'"$PROJECT_ROOT"'/lib/state/state.sh"
    source "'"$PROJECT_ROOT"'/lib/state/account.sh"
    source "'"$PROJECT_ROOT"'/lib/generators/ssh_config.sh"
    source "'"$PROJECT_ROOT"'/lib/generators/git_config.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/ssh.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/git.sh"
    load_state
    GAS_NO_PROMPT=true apply_git_config
  '
  [ "$status" -ne 0 ]
  [[ "$output" == *"Could not rename the temp file over $GIT_CONFIG"* ]]
  grep -qF "$GIT_CONFIG" "$MV_CALL_LOG"
  cmp -s "$TEST_TEMP_DIR/git.before" "$GIT_CONFIG"
  run find "$HOME" -maxdepth 1 -name '.gas-managed.*' -print
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

# --- Issue #166: interactive decline of the managed-block confirm ---
# Both precheck prompts are guarded by -t 0, so plain bats fixtures (no TTY)
# can never reach them. These fixtures drive the real entry point under a
# PTY (run_pty in test_helper.bash) and answer "n" at the confirm, pinning
# the decided keep-and-skip semantics: the existing managed block is kept
# byte-preserved, nothing is installed for that component, the remaining
# steps continue, the summary reports the block as kept, and the exit
# status is 0.

# Shared fixture: one account, a pre-existing SSH key (skips ensure_ssh_key's
# prompts), one real repo in the workspace (the e2e-proven remotes path), and
# an ssh-keyscan stub holding the CLI's own pinned keys so
# ensure_github_known_hosts verifies offline — no network, no set -e abort
# through the real entry point.
setup_decline_fixture() {
  create_test_state
  save_state
  touch "$HOME/.ssh/id_personal"
  mkdir -p "$HOME/workspace/personal"
  git init -q "$HOME/workspace/personal/demo"
  git -C "$HOME/workspace/personal/demo" remote add origin https://github.com/octo/demo.git

  local stub_bin="$TEST_TEMP_DIR/ptybin"
  mkdir -p "$stub_bin"
  gas_github_known_host_keys > "$TEST_TEMP_DIR/published-keys"
  printf '#!/usr/bin/env bash\ncat "%s"\n' "$TEST_TEMP_DIR/published-keys" > "$stub_bin/ssh-keyscan"
  chmod +x "$stub_bin/ssh-keyscan"
  export PATH="$stub_bin:$PATH"
}

@test "cmd_apply keeps the existing managed SSH block on interactive decline (issue #166)" {
  setup_decline_fixture

  # A managed SSH block holding an alias no longer in config.json — the
  # unknown-alias confirm fires. No managed Git block: only one prompt.
  cat > "$SSH_CONFIG" <<SSHEOF
$MARKER_START
Host gh-personal
  HostName github.com
Host gh-stale
  HostName github.com
$MARKER_END
SSHEOF
  cp "$SSH_CONFIG" "$TEST_TEMP_DIR/ssh.before"
  printf 'n\n' > "$TEST_TEMP_DIR/answers"

  run run_pty "$TEST_TEMP_DIR/answers" bash "$PROJECT_ROOT/git-auto-switch" apply
  if [ "$status" -eq 127 ]; then
    skip "python3 (pty module) not available — no PTY driver"
  fi
  [ "$status" -eq 0 ]

  # The TTY-only confirm fired and was declined.
  [[ "$output" == *"Remove these aliases from the managed SSH block?"* ]]
  [[ "$output" == *"Keeping existing managed SSH block"* ]]

  # The existing block is byte-preserved: nothing installed, one marker pair.
  cmp -s "$TEST_TEMP_DIR/ssh.before" "$SSH_CONFIG"
  [ "$(grep -c "$MARKER_START" "$SSH_CONFIG")" -eq 1 ]
  grep -q "gh-stale" "$SSH_CONFIG"

  # The summary reports the SSH block as kept, never as updated; the Git
  # block installed normally; the run still exits 0 (keep-and-skip).
  [[ "$output" == *"SSH config kept"* ]]
  [[ "$output" != *"SSH config updated"* ]]
  [[ "$output" == *"Git includeIf blocks configured"* ]]
  [[ "$output" != *"Configuration applied successfully"* ]]
}

@test "cmd_apply keeps the existing managed Git includeIf block on interactive decline (issue #166)" {
  setup_decline_fixture

  # No managed SSH block (installs cleanly, no prompt); a managed Git block
  # holding a workspace no longer in config.json — the confirm fires.
  cat > "$GIT_CONFIG" <<GITEOF
$MARKER_START
[includeIf "gitdir:$HOME/workspace/stale/"]
  path = $HOME/.gitconfig-stale
$MARKER_END
GITEOF
  cp "$GIT_CONFIG" "$TEST_TEMP_DIR/git.before"
  printf 'n\n' > "$TEST_TEMP_DIR/answers"

  run run_pty "$TEST_TEMP_DIR/answers" bash "$PROJECT_ROOT/git-auto-switch" apply
  if [ "$status" -eq 127 ]; then
    skip "python3 (pty module) not available — no PTY driver"
  fi
  [ "$status" -eq 0 ]

  [[ "$output" == *"Remove these workspaces from the managed Git includeIf block?"* ]]
  [[ "$output" == *"Keeping existing managed Git includeIf block"* ]]
  [[ "$output" == *"Git includeIf block kept"* ]]
  [[ "$output" != *"Git includeIf blocks configured"* ]]
  [[ "$output" == *"SSH config updated"* ]]
  [[ "$output" != *"Configuration applied successfully"* ]]

  # The managed block itself is preserved, marker pair included. The file as
  # a whole is not byte-compared: step 4 legitimately appends core.hooksPath
  # to .gitconfig after the decline.
  [ "$(sed -n "/$MARKER_START/,/$MARKER_END/p" "$GIT_CONFIG")" = \
     "$(sed -n "/$MARKER_START/,/$MARKER_END/p" "$TEST_TEMP_DIR/git.before")" ]
  [ "$(grep -c "$MARKER_START" "$GIT_CONFIG")" -eq 1 ]
  grep -q "workspace/stale" "$GIT_CONFIG"
  # The per-account file was already written before the precheck — apply is
  # not transactional, and the README says so.
  [ -f "$HOME/.gitconfig-personal" ]
  # The replacement block (the current workspace) was not installed.
  run grep -q "workspace/personal" "$GIT_CONFIG"
  [ "$status" -ne 0 ]
}

@test "cmd_apply keeps both managed blocks when both confirms are declined (issue #166)" {
  setup_decline_fixture

  cat > "$SSH_CONFIG" <<SSHEOF
$MARKER_START
Host gh-stale
  HostName github.com
$MARKER_END
SSHEOF
  cat > "$GIT_CONFIG" <<GITEOF
$MARKER_START
[includeIf "gitdir:$HOME/workspace/stale/"]
  path = $HOME/.gitconfig-stale
$MARKER_END
GITEOF
  cp "$SSH_CONFIG" "$TEST_TEMP_DIR/ssh.before"
  cp "$GIT_CONFIG" "$TEST_TEMP_DIR/git.before"
  printf 'n\nn\n' > "$TEST_TEMP_DIR/answers"

  run run_pty "$TEST_TEMP_DIR/answers" bash "$PROJECT_ROOT/git-auto-switch" apply
  if [ "$status" -eq 127 ]; then
    skip "python3 (pty module) not available — no PTY driver"
  fi
  [ "$status" -eq 0 ]

  [[ "$output" == *"Remove these aliases from the managed SSH block?"* ]]
  [[ "$output" == *"Remove these workspaces from the managed Git includeIf block?"* ]]
  [[ "$output" == *"SSH config kept"* ]]
  [[ "$output" == *"Git includeIf block kept"* ]]
  [[ "$output" == *"kept managed block"* ]]
  [[ "$output" != *"Configuration applied successfully"* ]]

  # SSH config is byte-preserved (nothing else writes it after a decline);
  # the Git managed block region is preserved (step 4 may still append
  # core.hooksPath to .gitconfig).
  cmp -s "$TEST_TEMP_DIR/ssh.before" "$SSH_CONFIG"
  [ "$(sed -n "/$MARKER_START/,/$MARKER_END/p" "$GIT_CONFIG")" = \
     "$(sed -n "/$MARKER_START/,/$MARKER_END/p" "$TEST_TEMP_DIR/git.before")" ]
  [ "$(grep -c "$MARKER_START" "$SSH_CONFIG")" -eq 1 ]
  [ "$(grep -c "$MARKER_START" "$GIT_CONFIG")" -eq 1 ]
}

@test "cmd_apply resets the kept-block flags at the start of every run (issue #166)" {
  setup_decline_fixture
  setup_apply_command

  # A stale managed SSH block, removed non-interactively this run.
  cat > "$SSH_CONFIG" <<SSHEOF
$MARKER_START
Host gh-stale
  HostName github.com
$MARKER_END
SSHEOF

  # Leftovers from a previous decline in the same shell must not leak into
  # this run's summary: cmd_apply resets both flags next to GAS_REMOVED_*.
  export GAS_SSH_BLOCK_KEPT=true GAS_GIT_BLOCK_KEPT=true

  run cmd_apply --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"SSH config updated"* ]]
  [[ "$output" == *"Git includeIf blocks configured"* ]]
  [[ "$output" == *"Configuration applied successfully"* ]]
}

@test "apply_to_current_repo stays under the 80-line ceiling (issue #183, AC1)" {
  # AC1 pins the per-repo apply function at <= 80 lines after the helper
  # extraction, measured from the definition line to the closing brace
  # (column 0) — the same span and awk measure issue #112's ceiling test
  # uses for the four cmd_* functions in test/commands.bats.
  local lines
  lines=$(awk '
    index($0, "apply_to_current_repo() {") == 1 { start = NR }
    start && /^}/ { print NR - start + 1; exit }
  ' "$PROJECT_ROOT/lib/commands/apply.sh")
  [ -n "$lines" ]
  [ "$lines" -le 80 ]
}

# --- Interactive empty passphrase: confirm an unencrypted key ---
# The passphrase prompt is guarded by -t 0, so these drive ensure_ssh_key
# under a PTY (run_pty in test_helper.bash) with the real ssh-keygen against
# the temporary HOME.
# An optional second argument sets GAS_NO_PASSPHRASE (the --no-passphrase flag).
write_keygen_driver() {
  local account="$1" no_passphrase="${2:-}"
  cat > "$TEST_TEMP_DIR/keygen-driver.sh" <<DRIVER_EOF
#!/usr/bin/env bash
export HOME="$HOME"
unset GAS_SSH_PASSPHRASE GAS_NO_PASSPHRASE
${no_passphrase:+GAS_NO_PASSPHRASE=$no_passphrase}
GAS_NO_PROMPT=false
for m in core/constants core/logger core/utils state/state applicators/ssh; do
  source "$PROJECT_ROOT/lib/\$m.sh"
done
ensure_ssh_key '$account'
DRIVER_EOF
}

@test "ensure_ssh_key creates an unencrypted key when an empty passphrase is confirmed on a TTY" {
  create_test_state
  unset -f ssh-keygen 2>/dev/null || true
  write_keygen_driver "$(get_account "personal")"
  # Empty passphrase, "y" at the unencrypted confirm, Enter at the GitHub pause.
  printf '\ny\n\n' > "$TEST_TEMP_DIR/answers"

  run run_pty "$TEST_TEMP_DIR/answers" bash "$TEST_TEMP_DIR/keygen-driver.sh"
  if [ "$status" -eq 127 ]; then
    skip "python3 (pty module) not available — no PTY driver"
  fi
  [ "$status" -eq 0 ]
  [[ "$output" == *"Create an UNENCRYPTED SSH key for account 'personal'"* ]]
  [[ "$output" == *"confirmed interactively"* ]]
  [ -f "$HOME/.ssh/id_personal" ]
  # The key really has no passphrase: an empty -P decrypts it.
  ssh-keygen -y -P "" -f "$HOME/.ssh/id_personal" >/dev/null
}

@test "ensure_ssh_key generates nothing when an empty passphrase is declined on a TTY" {
  create_test_state
  unset -f ssh-keygen 2>/dev/null || true
  write_keygen_driver "$(get_account "personal")"
  printf '\nn\n' > "$TEST_TEMP_DIR/answers"

  run run_pty "$TEST_TEMP_DIR/answers" bash "$TEST_TEMP_DIR/keygen-driver.sh"
  if [ "$status" -eq 127 ]; then
    skip "python3 (pty module) not available — no PTY driver"
  fi
  [ "$status" -ne 0 ]
  [[ "$output" == *"Aborted: no key generated for account 'personal'"* ]]
  [ ! -f "$HOME/.ssh/id_personal" ]
}

# --- --no-passphrase on a TTY still asks the issue #72 generate confirm ---
# The flag only opts out of the passphrase; it must not skip the confirm that
# guards a missing key at a possibly wrong saved path.
@test "ensure_ssh_key with --no-passphrase on a TTY generates nothing when the generate confirm is declined" {
  create_test_state
  unset -f ssh-keygen 2>/dev/null || true
  write_keygen_driver "$(get_account "personal")" true
  printf 'n\n' > "$TEST_TEMP_DIR/answers"

  run run_pty "$TEST_TEMP_DIR/answers" bash "$TEST_TEMP_DIR/keygen-driver.sh"
  if [ "$status" -eq 127 ]; then
    skip "python3 (pty module) not available — no PTY driver"
  fi
  [ "$status" -ne 0 ]
  [[ "$output" == *"Generate a new SSH key for account 'personal'"* ]]
  [[ "$output" == *"Aborted: no key generated for account 'personal'"* ]]
  [ ! -f "$HOME/.ssh/id_personal" ]
}

@test "ensure_ssh_key with --no-passphrase on a TTY creates an unencrypted key when the generate confirm is accepted" {
  create_test_state
  unset -f ssh-keygen 2>/dev/null || true
  write_keygen_driver "$(get_account "personal")" true
  # "y" at the generate confirm, Enter at the GitHub pause.
  printf 'y\n\n' > "$TEST_TEMP_DIR/answers"

  run run_pty "$TEST_TEMP_DIR/answers" bash "$TEST_TEMP_DIR/keygen-driver.sh"
  if [ "$status" -eq 127 ]; then
    skip "python3 (pty module) not available — no PTY driver"
  fi
  [ "$status" -eq 0 ]
  [[ "$output" == *"Generate a new SSH key for account 'personal'"* ]]
  [[ "$output" == *"explicit --no-passphrase opt-out"* ]]
  [[ "$output" != *"Create an UNENCRYPTED SSH key"* ]]
  [ -f "$HOME/.ssh/id_personal" ]
  ssh-keygen -y -P "" -f "$HOME/.ssh/id_personal" >/dev/null
}

@test "apply problems come with a hint on stderr (issue #220)" {
  init_state
  save_state
  run_gas apply
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"No accounts configured. Nothing to apply."*"hint: run 'gas add' to add an account"* ]]

  # The fixture's key file does not exist.
  create_test_state
  save_state
  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
  run_gas apply personal
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"SSH key not found: $HOME/.ssh/id_personal"*"hint: run 'gas apply' without an account to generate the key"* ]]

  # Two accounts with the same SSH alias.
  STATE_JSON="$(jq '.accounts += [.accounts[0] | .id = "copy"]' <<< "$STATE_JSON")"
  save_state
  run_gas apply
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"error: Invalid state"*"hint: fix the errors above in $CONFIG_FILE, then run 'gas apply' again"* ]]
}

@test "gas apply does not claim to rewrite a remote in a locked repository (issue #242)" {
  setup_decline_fixture
  local repo="$HOME/workspace/personal/demo"
  git -C "$repo" remote set-url origin "git@github.com:octo/demo.git"
  touch "$repo/.git/config.lock"
  cd "$HOME"

  GAS_SCAN_CACHE_TTL=0 GAS_REMOTE_ACCESS_CHECK=false \
    run bash "$PROJECT_ROOT/git-auto-switch" apply --yes
  [ "$status" -eq 0 ]
  [ "$(git -C "$repo" remote get-url origin)" = "git@github.com:octo/demo.git" ]
  [[ "$output" != *"Rewrote remote"* ]]
  [[ "$output" == *"rewritten: 0, skipped: 0, broken: 1"* ]]
  [[ "$output" == *"Git could not change the remote in $repo"* ]]
}

# An account without a usable ssh_key_path, next to one that has a key path.
# ssh_key_path is optional in the state: $1 is "absent" or "empty".
setup_no_key_path_fixture() {
  create_test_state
  STATE_JSON="$(jq --arg home "$HOME" --arg kind "$1" '
    .accounts = [(.accounts[0]
      | .id = "nokey" | .name = "No Key" | .ssh_alias = "gh-nokey"
      | .workspaces = ["\($home)/workspace/nokey"]
      | if $kind == "absent" then del(.ssh_key_path) else .ssh_key_path = "" end)]
      + .accounts' <<< "$STATE_JSON")"
  save_state
  mkdir -p "$HOME/cwd"
  cd "$HOME/cwd"
}

@test "gas apply creates no key for an account without an SSH key path (issue #245)" {
  local kind host
  for kind in absent empty; do
    rm -rf "$HOME/.ssh" "$HOME/cwd"
    setup_no_key_path_fixture "$kind"

    run_gas apply --yes --no-passphrase
    [ "$status" -eq 0 ]
    [ -z "$(ls -A "$HOME/cwd")" ]
    [[ "$stderr" == *"Account 'nokey' has no SSH key path"*"hint: set ssh_key_path for 'nokey' in $CONFIG_FILE"* ]]
    [[ "$stderr" != *"Account 'personal' has no SSH key path"* ]]

    # The other account still gets its key, and ssh accepts the config file:
    # an empty IdentityFile makes it reject the file for every host.
    [ -f "$HOME/.ssh/id_personal" ]
    for host in gh-nokey gh-personal example.com; do
      ssh -F "$HOME/.ssh/config" -G "$host" > /dev/null
    done
  done
}

@test "gas apply <id> names the account without an SSH key path (issue #245)" {
  local kind
  for kind in absent empty; do
    rm -rf "$HOME/cwd"
    setup_no_key_path_fixture "$kind"
    setup_test_repo "$HOME/cwd" "git@github.com:user/repo.git"

    run_gas apply nokey
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"Account 'nokey' has no SSH key path"*"hint: set ssh_key_path for 'nokey' in $CONFIG_FILE"* ]]
    [[ "$stderr" != *"SSH key not found"* ]]
    [ -z "$(git status --porcelain)" ]
  done
}

@test "gas apply shields an account without an SSH key path from a global core.sshCommand (issue #245)" {
  local kind repo="$HOME/workspace/nokey/repo"
  git config --global core.sshCommand "ssh -i ~/.ssh/id_other"
  for kind in absent empty; do
    rm -rf "$repo"
    setup_no_key_path_fixture "$kind"
    setup_test_repo "$repo" "git@github.com:user/repo.git"

    run_gas apply --yes --no-passphrase
    [ "$status" -eq 0 ]
    [ "$(git -C "$repo" config --get core.sshCommand)" = "ssh" ]
    [ "$(git -C "$HOME" config --get core.sshCommand)" = "ssh -i ~/.ssh/id_other" ]
  done
}

# Two accounts with their own key and workspace, applied system-wide, and the
# repositories $REPO and $SIBLING in the workspace of 'work'.
setup_override_fixture() {
  create_test_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
  save_state
  export GAS_SCAN_CACHE_TTL=0
  REPO="$HOME/workspace/work/override"
  SIBLING="$HOME/workspace/work/sibling"
  local repo
  for repo in "$REPO" "$SIBLING"; do
    setup_test_repo "$repo" "git@github.com:user/repo.git"
    git config --unset user.email
  done
  cd "$REPO"
  run_gas apply --yes --no-passphrase
  [ "$status" -eq 0 ]
}

# first_offered_key <repo> — the first key that the SSH command of <repo>
# offers to the host of its origin.
first_offered_key() {
  local host
  host=$(git -C "$1" remote get-url origin)
  host="${host#git@}"
  sh -c "$(git -C "$1" config core.sshCommand) -F \"\$HOME/.ssh/config\" -G ${host%%:*}" \
    | awk '$1 == "identityfile" { print $2; exit }'
}

@test "gas apply <id> offers the account's key inside another account's workspace (issue #258)" {
  setup_override_fixture
  [ "$(first_offered_key "$REPO")" = "$HOME/.ssh/id_work" ]

  run_gas apply personal
  [ "$status" -eq 0 ]
  [ "$(git -C "$REPO" config core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_personal\"" ]
  [ "$(first_offered_key "$REPO")" = "$HOME/.ssh/id_personal" ]

  [ "$(git -C "$SIBLING" config core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_work\"" ]
  [ "$(first_offered_key "$SIBLING")" = "$HOME/.ssh/id_work" ]
}

@test "gas apply <id> names no key for an account without a key path (issue #258)" {
  setup_override_fixture
  STATE_JSON=$(jq 'del(.accounts[0].ssh_key_path)' <<< "$STATE_JSON")
  save_state

  run_gas apply personal
  [ "$status" -eq 0 ]
  [ "$(git -C "$REPO" config core.sshCommand)" = "ssh" ]
}

@test "gas apply <id> --dry-run previews the SSH command without setting it (issue #258)" {
  setup_override_fixture

  run_gas apply personal --dry-run
  [ "$status" -eq 0 ]
  [[ "$output$stderr" == *"[dry-run] Would set local core.sshCommand: ssh -i \"$HOME/.ssh/id_personal\""* ]]
  [ -z "$(git -C "$REPO" config --local core.sshCommand)" ]
}

@test "gas apply <id> names the user's own core.sshCommand that it replaces (issue #258)" {
  setup_override_fixture
  git -C "$REPO" config core.sshCommand "ssh -v"

  run_gas apply personal
  [ "$status" -eq 0 ]
  [[ "$output$stderr" == *"Replacing the local core.sshCommand: ssh -v"* ]]

  # The second run replaces its own value.
  run_gas apply work
  [ "$status" -eq 0 ]
  [[ "$output$stderr" != *"Replacing"* ]]
  [ "$(first_offered_key "$REPO")" = "$HOME/.ssh/id_work" ]
}

@test "a system-wide gas apply gives a repository its workspace key back with the remote (issue #258)" {
  setup_override_fixture
  run_gas apply personal
  [ "$status" -eq 0 ]

  run_gas apply --yes --no-passphrase
  [ "$status" -eq 0 ]
  [ "$(git -C "$REPO" remote get-url origin)" = "git@gh-work:user/repo.git" ]
  [ "$(first_offered_key "$REPO")" = "$HOME/.ssh/id_work" ]
  [ -z "$(git -C "$REPO" config --local --get-regexp 'sshcommand')" ]
}

@test "a system-wide gas apply keeps the user's own core.sshCommand (issue #258)" {
  setup_override_fixture
  run_gas apply personal
  [ "$status" -eq 0 ]
  git -C "$REPO" config core.sshCommand "ssh -v"

  run_gas apply --yes --no-passphrase
  [ "$status" -eq 0 ]
  [ "$(git -C "$REPO" remote get-url origin)" = "git@gh-work:user/repo.git" ]
  [ "$(git -C "$REPO" config --local core.sshCommand)" = "ssh -v" ]
}

@test "a system-wide gas apply --dry-run keeps the SSH command of an override (issue #258)" {
  setup_override_fixture
  run_gas apply personal
  [ "$status" -eq 0 ]

  run_gas apply --dry-run --yes --no-passphrase
  [ "$status" -eq 0 ]
  [[ "$output" == *"[dry-run] Would remove local core.sshCommand in $REPO: ssh -i \"$HOME/.ssh/id_personal\""* ]]
  [ "$(git -C "$REPO" config --local core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_personal\"" ]
  [ "$(git -C "$REPO" config --local gas.sshCommand)" = "ssh -i \"$HOME/.ssh/id_personal\"" ]
}

# --- Issue #227: a dry run writes nothing ------------------------------------

# home_snapshot — name, type, mode, size, time and content of everything under
# HOME, the repositories in the workspaces included.
home_snapshot() {
  (
    cd "$HOME"
    find . -exec ls -ld {} + | sort
    find . -type f -exec cksum {} + | sort
  )
}

# Two accounts that were never applied. 'personal' has a key, 'work' does not.
# ssh-keyscan and ssh-keygen fail the test when a dry run starts them.
setup_dry_run_fixture() {
  create_test_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
  save_state
  touch "$HOME/.ssh/id_personal"
  printf 'Host example.com\n  User me\n' > "$HOME/.ssh/config"
  printf '[alias]\n  st = status\n' > "$HOME/.gitconfig"
  cp "$HOME/.ssh/config" "$HOME/.ssh/config.bak"
  setup_test_repo "$HOME/workspace/personal/scp" "git@github.com:user/scp.git"
  setup_test_repo "$HOME/workspace/work/https" "https://github.com/user/https.git"
  # A cache file that a real run evicts.
  mkdir -p "$CONFIG_DIR/cache/repo-scans"
  printf '# gas-repo-scan v1 1\n/gone\n' > "$CONFIG_DIR/cache/repo-scans/scan-1-1"

  local bin="$TEST_TEMP_DIR/no-key-tools" tool
  mkdir -p "$bin"
  for tool in ssh-keyscan ssh-keygen; do
    printf '#!/bin/sh\necho "%s ran" >> "%s"\nexit 1\n' "$tool" "$TEST_TEMP_DIR/tools.log" > "$bin/$tool"
    chmod +x "$bin/$tool"
  done
  KEY_TOOLS_PATH="$bin:$PATH"
}

@test "gas apply --dry-run changes nothing under HOME before the first apply (issue #227)" {
  setup_dry_run_fixture
  local before
  before=$(home_snapshot)

  PATH="$KEY_TOOLS_PATH" run_gas apply --dry-run
  [ "$status" -eq 0 ]
  [ "$(home_snapshot)" = "$before" ]
  [ ! -e "$TEST_TEMP_DIR/tools.log" ]

  [[ "$output" == *"[dry-run] Would remove legacy world-readable backup copy: $SSH_CONFIG.bak"* ]]
  [[ "$output" == *"[dry-run] Would generate an SSH key for account 'work': $HOME/.ssh/id_work"* ]]
  [[ "$output" != *"SSH key for account 'personal'"* ]]
  [[ "$stderr" == *"set GAS_SSH_PASSPHRASE or use --no-passphrase"* ]]
  [[ "$output" == *"[dry-run] Would verify the github.com host keys and add them to $HOME/.ssh/known_hosts"* ]]
  [[ "$output" == *"[dry-run] Would install the pre-commit hook: $HOOKS_DIR/pre-commit"* ]]
  [[ "$output" == *"[dry-run] Would set the global core.hooksPath: $HOOKS_DIR"* ]]
  [[ "$output" == *"Old: git@github.com:user/scp.git"*"New: git@gh-personal:user/scp.git"* ]]
  [[ "$output" == *"Old: https://github.com/user/https.git"*"New: git@gh-work:user/https.git"* ]]
  [[ "$output" == *"in $HOME/workspace/work (would rewrite: 1, skipped: 0, broken: 0)"* ]]
  [[ "$output" == *"Dry-run complete"* ]]
  [[ "$output" != *"applied successfully"* ]]
}

@test "gas apply --dry-run lists what the real run then writes (issue #227)" {
  setup_dry_run_fixture
  touch "$HOME/.ssh/id_work"
  local file line count=0 preview

  run_gas apply --dry-run
  [ "$status" -eq 0 ]
  preview="$output"
  run_gas apply --yes
  [ "$status" -eq 0 ]

  for file in "$SSH_CONFIG" "$GIT_CONFIG" "$HOME/.gitconfig-personal" "$HOME/.gitconfig-work"; do
    [[ "$preview" == *"$file"* ]]
    while IFS= read -r line; do
      [[ $'\n'"$preview"$'\n' == *$'\n    '"$line"$'\n'* ]] || { echo "not previewed: $line"; return 1; }
      count=$((count + 1))
    done < <(if [[ "$file" == *config ]]; then sed -n "/$MARKER_START/,/$MARKER_END/p" "$file"; else cat "$file"; fi)
  done
  [ "$count" -gt 40 ]

  # Applied: a second preview finds nothing left to change.
  run_gas apply --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"No change to the managed block in $SSH_CONFIG"* ]]
  [[ "$output" == *"No change to the managed block in $GIT_CONFIG"* ]]
  [[ "$output" == *"No change to $HOME/.gitconfig-work"* ]]
  [[ "$output" == *"No change to the commit-msg hook"* ]]
  [[ "$output" == *"No change to the global core.hooksPath"* ]]
  [[ "$output" != *"Would replace"* && "$output" != *"Would write"* && "$output" != *"Would rewrite"* ]]
}

@test "gas apply --dry-run previews a changed and a removed account without writing (issue #227)" {
  setup_dry_run_fixture
  touch "$HOME/.ssh/id_work"
  run_gas apply --yes
  [ "$status" -eq 0 ]
  STATE_JSON=$(jq 'del(.accounts[1]) | .accounts[0].git_email = "new@personal.com"' <<< "$STATE_JSON")
  save_state
  echo "# edited" >> "$HOOKS_DIR/pre-push"
  local before
  before=$(home_snapshot)

  run_gas apply --dry-run
  [ "$status" -eq 0 ]
  [ "$(home_snapshot)" = "$before" ]
  [[ "$output" == *"[dry-run] Would write $HOME/.gitconfig-personal:"*"email = new@personal.com"* ]]
  [[ "$output" == *"  - gh-work"*"[dry-run] Would remove these aliases"* ]]
  [[ "$output" == *"  - $HOME/workspace/work"*"[dry-run] Would remove these workspaces"* ]]
  [[ "$output" == *"[dry-run] Would replace the managed block in $SSH_CONFIG with:"* ]]
  [[ "$output" == *"[dry-run] Would replace the managed block in $GIT_CONFIG with:"* ]]
  [[ "$output" == *"[dry-run] Would replace the pre-push hook: $HOOKS_DIR/pre-push"* ]]
}

@test "gas apply --dry-run asks nothing on a terminal (issue #227)" {
  setup_dry_run_fixture
  git config --global core.hooksPath "$HOME/my-hooks"
  printf '%s\nHost gh-gone\n%s\n' "$MARKER_START" "$MARKER_END" >> "$SSH_CONFIG"
  local before
  before=$(home_snapshot)

  # A prompt would wait for the answer and end in the alarm of run_pty.
  run run_pty /dev/null bash "$PROJECT_ROOT/git-auto-switch" apply --dry-run
  [ "$status" -ne 127 ] || skip "no PTY driver"
  [ "$status" -eq 0 ]
  [ "$(home_snapshot)" = "$before" ]
  [[ "$output" == *"Would remove these aliases"* ]]
  [[ "$output" == *"Would ask before replacing the global core.hooksPath '$HOME/my-hooks'"* ]]
  [[ "$output" != *"use --no-passphrase"* ]]
}

@test "gas apply <id> --dry-run changes nothing under HOME (issue #227)" {
  setup_dry_run_fixture
  cd "$HOME/workspace/work/https"
  local before
  before=$(home_snapshot)

  run_gas apply personal --dry-run
  [ "$status" -eq 0 ]
  [ "$(home_snapshot)" = "$before" ]
  [[ "$output" == *"[dry-run] Would remove legacy world-readable backup copy: $SSH_CONFIG.bak"* ]]
}

@test "gas apply --dry-run lists the same remotes as the real run after an alias is renamed (issue #227)" {
  setup_dry_run_fixture
  touch "$HOME/.ssh/id_work"
  export GAS_SCAN_CACHE_TTL=0
  run_gas apply --yes
  [ "$status" -eq 0 ]
  STATE_JSON=$(jq '.accounts[1].ssh_alias = "gh-new"' <<< "$STATE_JSON")
  save_state

  run_gas apply --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"Old: git@gh-work:user/https.git"*"New: git@gh-new:user/https.git"* ]]
  [[ "$output" == *"in $HOME/workspace/work (would rewrite: 1, skipped: 0, broken: 0)"* ]]

  run_gas apply --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"in $HOME/workspace/work (rewritten: 1, skipped: 0, broken: 0)"* ]]
  [ "$(git -C "$HOME/workspace/work/https" remote get-url origin)" = "git@gh-new:user/https.git" ]
}

@test "gas apply leaves a remote whose removed alias the user maps to another host (issue #227)" {
  setup_dry_run_fixture
  touch "$HOME/.ssh/id_work"
  export GAS_SCAN_CACHE_TTL=0
  run_gas apply --yes
  [ "$status" -eq 0 ]
  STATE_JSON=$(jq '.accounts[1].ssh_alias = "gh-new"' <<< "$STATE_JSON")
  save_state
  local own=$'Host gh-work\n  HostName gitlab.internal' block place mode
  block=$(cat "$SSH_CONFIG")

  for place in above below; do
    for mode in --dry-run --yes; do
      if [[ "$place" == above ]]; then
        printf '%s\n\n%s\n' "$own" "$block" > "$SSH_CONFIG"
      else
        printf '%s\n\n%s\n' "$block" "$own" > "$SSH_CONFIG"
      fi
      run_gas apply "$mode"
      [ "$status" -eq 0 ]
      [[ "$output" == *"Leaving non-GitHub host 'gh-work' unchanged"* ]] || { echo "$place $mode: $output"; return 1; }
      [ "$(git -C "$HOME/workspace/work/https" remote get-url origin)" = "git@gh-work:user/https.git" ]
    done
  done
}

# setup_removed_aliases_fixture — a managed block with two aliases that are not
# in config.json: 'internal' maps to a GitLab host, 'gh-old' to github.com.
setup_removed_aliases_fixture() {
  setup_dry_run_fixture
  touch "$HOME/.ssh/id_work"
  printf '%s\nHost internal\n  HostName gitlab.corp.net\nHost gh-old\n  HostName github.com\n%s\n' \
    "$MARKER_START" "$MARKER_END" > "$SSH_CONFIG"
  INTERNAL_REPO="$HOME/workspace/personal/internal"
  OLD_REPO="$HOME/workspace/personal/old"
  setup_test_repo "$INTERNAL_REPO" "git@internal:team/app.git"
  setup_test_repo "$OLD_REPO" "git@gh-old:user/old.git"
}

@test "gas apply leaves a remote whose removed alias the managed block maps to another host (issue #227)" {
  setup_removed_aliases_fixture
  local mode

  for mode in --dry-run --yes; do
    run_gas apply "$mode"
    [ "$status" -eq 0 ]
    [[ "$output" == *"  - internal"* ]]
    [[ "$output" == *"Leaving non-GitHub host 'internal' unchanged in $INTERNAL_REPO"* ]] || { echo "$mode: $output"; return 1; }
    [[ "$output" == *"Old: git@gh-old:user/old.git"*"New: git@gh-personal:user/old.git"* ]]
    [ "$(git -C "$INTERNAL_REPO" remote get-url origin)" = "git@internal:team/app.git" ]
  done
  [ "$(git -C "$OLD_REPO" remote get-url origin)" = "git@gh-personal:user/old.git" ]
}

@test "gas apply <id> leaves a remote whose removed alias the managed block maps to another host (issue #227)" {
  setup_removed_aliases_fixture
  local mode url block
  block=$(cat "$SSH_CONFIG")

  for url in "git@internal:team/app.git" "ssh://git@internal/team/app.git"; do
    git -C "$INTERNAL_REPO" remote set-url origin "$url"
    for mode in --dry-run --yes; do
      # Every real run removes the two aliases again.
      printf '%s\n' "$block" > "$SSH_CONFIG"
      cd "$INTERNAL_REPO"
      run_gas apply personal "$mode"
      [ "$status" -eq 0 ]
      [[ "$output" == *"Leaving non-GitHub host 'internal' unchanged"* ]] || { echo "$url $mode: $output"; return 1; }
      [ "$(git remote get-url origin)" = "$url" ]
    done
  done

  printf '%s\n' "$block" > "$SSH_CONFIG"
  cd "$OLD_REPO"
  run_gas apply personal --yes
  [ "$status" -eq 0 ]
  [ "$(git remote get-url origin)" = "git@gh-personal:user/old.git" ]
}

@test "gas apply <id> --dry-run agrees with the real run when the user maps a removed alias to another host (issue #227)" {
  setup_removed_aliases_fixture
  # The user's own entry is below the managed one, so ssh used that one so far.
  printf '\nHost gh-old\n  HostName gitlab.corp.net\n' >> "$SSH_CONFIG"
  cd "$OLD_REPO"
  local before mode
  before=$(home_snapshot)

  for mode in --dry-run --yes; do
    run_gas apply personal "$mode"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Leaving non-GitHub host 'gh-old' unchanged in $OLD_REPO"* ]] || { echo "$mode: $output"; return 1; }
    [[ "$output" != *"normalize origin"* ]]
    [ "$(git remote get-url origin)" = "git@gh-old:user/old.git" ]
    if [[ "$mode" == --dry-run ]]; then
      [ "$(home_snapshot)" = "$before" ]
      [[ "$output" == *"[dry-run] Would remove alias 'internal' from the managed block"* ]]
      [[ "$output" == *"[dry-run] Would remove alias 'gh-old' from the managed block"* ]]
    fi
  done
}

@test "gas apply <id> keeps an aliased origin when the account has no access to it (issue #227)" {
  setup_override_fixture
  touch "$HOME/.ssh/id_personal"
  seed_known_hosts
  setup_git_ls_remote_stub
  export GAS_REMOTE_ACCESS_CHECK=true
  local url key="ssh -i \"$HOME/.ssh/id_personal\""

  for url in "git@gh-work:user/repo.git" "ssh://git@gh-work/user/repo.git"; do
    git -C "$REPO" remote set-url origin "$url"
    GIT_STUB_LS_REMOTE_RC=128 GIT_STUB_LS_REMOTE_ERR="ERROR: Repository not found." \
      PATH="$GIT_STUB_BIN:$PATH" run_gas apply personal
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"has no access to git@gh-personal:user/repo.git"*"left unchanged"* ]]
    [ "$(git -C "$REPO" remote get-url origin)" = "$url" ] || { echo "$url became $(git -C "$REPO" remote get-url origin)"; return 1; }
    [ "$(git -C "$REPO" config --local core.sshCommand)" = "$key" ]

    # With access, the same URL is rewritten. The denial is cached per account.
    rm -rf "$CONFIG_DIR/cache"
    PATH="$GIT_STUB_BIN:$PATH" run_gas apply personal
    [ "$status" -eq 0 ]
    [ "$(git -C "$REPO" remote get-url origin)" = "git@gh-personal:user/repo.git" ]
    rm -rf "$CONFIG_DIR/cache"
  done
  [ "$(ls_remote_call_count)" -eq 4 ]
}

@test "gas apply <id> keeps an aliased origin in an excluded repository (issue #227)" {
  setup_override_fixture
  touch "$REPO/.gas-exclude"
  local url mode

  for url in "git@gh-work:user/repo.git" "ssh://git@gh-work/user/repo.git"; do
    git -C "$REPO" remote set-url origin "$url"
    for mode in --dry-run --yes; do
      run_gas apply personal "$mode"
      [ "$status" -eq 0 ]
      [[ "$output" == *"Skipped excluded repository: $REPO"* ]]
      [[ "$output" != *"normalize origin"* ]]
      [ "$(git -C "$REPO" remote get-url origin)" = "$url" ]
    done
  done
}

# setup_ambiguous_accounts <first> <second> — dev, whose SSH alias is the id of
# work, and work, saved in the given order, with a repository of neither
# (issue #266).
setup_ambiguous_accounts() {
  init_state
  STATE_JSON=$(jq --arg order "$1 $2" '
    {dev: {id: "dev", name: "Dev", ssh_alias: "work", git_name: "Dev", git_email: "dev@example.com", workspaces: ["~/dev"]},
     work: {id: "work", name: "Work", ssh_alias: "gh-w2", git_name: "Work", git_email: "work@example.com", workspaces: ["~/work"]}} as $all
    | .accounts = ($order | split(" ") | map($all[.]))' <<< "$STATE_JSON")
  save_state
  setup_test_repo "$HOME/some/repo" "git@github.com:user/repo.git"
}

@test "apply prefers the account with the id over another account's SSH alias (issue #266)" {
  setup_apply_command
  local order
  for order in "dev work" "work dev"; do
    # shellcheck disable=SC2086 # two arguments
    setup_ambiguous_accounts $order 2>/dev/null
    run apply_to_current_repo work
    [ "$status" -eq 0 ]
    [[ "$output" == *"Applying account 'work'"* ]]
    [ "$(git config --local user.email)" = "work@example.com" ]
    # The other ways to name both accounts still work.
    [ "$(get_account_by_id_or_alias dev | jq -r .id)" = "dev" ]
    [ "$(get_account_by_id_or_alias gh-w2 | jq -r .id)" = "work" ]
    [ -z "$(get_account_by_id_or_alias nobody)" ]
    cd "$PROJECT_ROOT"
    rm -rf "$HOME/some/repo"
  done
}

@test "gas apply names both accounts when an id is another account's SSH alias (issue #266)" {
  local order
  for order in "dev work" "work dev"; do
    # shellcheck disable=SC2086 # two arguments
    setup_ambiguous_accounts $order
    run_gas apply work
    [ "$status" -eq 1 ]
    [[ "$stderr" == *"SSH alias 'work' of account 'dev' is also the id of account 'work'"* ]]
    [ "$(git config --local user.email)" = "initial@example.com" ]
    [ "$(git remote get-url origin)" = "git@github.com:user/repo.git" ]
    cd "$PROJECT_ROOT"
    rm -rf "$HOME/some/repo"
  done
}
