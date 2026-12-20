#!/usr/bin/env bats

load test_helper

@test "apply_ssh_config creates SSH config with markers" {
  create_test_state

  apply_ssh_config

  # Check SSH config file exists
  [ -f "$SSH_CONFIG" ]

  # Check markers are present
  grep -q "$MARKER_START" "$SSH_CONFIG"
  grep -q "$MARKER_END" "$SSH_CONFIG"

  # Check host entry
  grep -q "Host gh-personal" "$SSH_CONFIG"
}

@test "remove_managed_ssh_config removes only managed block" {
  # Create SSH config with managed and unmanaged content
  cat > "$SSH_CONFIG" <<EOF
Host existing-host
  HostName example.com

$MARKER_START
Host gh-old
  HostName github.com
$MARKER_END

Host another-host
  HostName test.com
EOF

  remove_managed_ssh_config

  # Managed block should be removed
  run grep -q "gh-old" "$SSH_CONFIG"
  [ "$status" -ne 0 ]
  run grep -q "$MARKER_START" "$SSH_CONFIG"
  [ "$status" -ne 0 ]

  # Other content should remain
  grep -q "existing-host" "$SSH_CONFIG"
  grep -q "another-host" "$SSH_CONFIG"
}

@test "apply_git_config creates per-account config files" {
  create_test_state

  apply_git_config

  # Check per-account config exists
  [ -f "$HOME/.gitconfig-personal" ]

  # Check content
  grep -q "john@personal.com" "$HOME/.gitconfig-personal"
}

@test "apply_pre_commit_hook creates executable hook" {
  apply_pre_commit_hook

  # Check hook exists
  [ -f "$HOOKS_DIR/pre-commit" ]

  # Check it's executable
  [ -x "$HOOKS_DIR/pre-commit" ]
}

@test "backup creates timestamped backup" {
  # Create a file to backup
  echo "test content" > "$SSH_CONFIG"

  backup_ssh_config

  # Check backup directory was created
  local backup_count
  backup_count=$(find "$BACKUP_DIR" -name "ssh_config" 2>/dev/null | wc -l)
  [ "$backup_count" -ge 1 ]
}

@test "apply_ssh_config enforces 0700 on ~/.ssh" {
  create_test_state
  chmod 755 "$HOME/.ssh" # simulate drifted permissions

  apply_ssh_config

  [ "$(file_mode "$HOME/.ssh")" = "700" ]
  [ "$(file_mode "$SSH_CONFIG")" = "600" ]
}

# --- Issue #70: unknown managed accounts/aliases ---

@test "extract_managed_ssh_aliases lists aliases from managed block (issue #70)" {
  # Write a fake ssh config with a managed block containing two aliases
  cat > "$SSH_CONFIG" <<EOF
Host other
  HostName example.com

$MARKER_START
# Managed by git-auto-switch - DO NOT EDIT

Host gh-personal
  HostName github.com
  User git
  IdentityFile ~/.ssh/id_personal
  IdentitiesOnly yes

Host gh-work
  HostName github.com
  User git
  IdentityFile ~/.ssh/id_work
  IdentitiesOnly yes

$MARKER_END
EOF

  local aliases
  aliases=$(extract_managed_ssh_aliases "$SSH_CONFIG")
  echo "$aliases" | grep -qx "gh-personal"
  echo "$aliases" | grep -qx "gh-work"
}

# --- Issue #92: extractor edge-case regression tests (pins the #91 portable
# sed -E fix by behavior on both GNU and BSD sed) ---

@test "extract_managed_ssh_aliases emits one alias per line for multiple managed hosts (issue #92)" {
  cat > "$SSH_CONFIG" <<EOF
$MARKER_START
Host gh-one
  HostName github.com
Host gh-two
  HostName github.com
Host gh-three
  HostName github.com
$MARKER_END
EOF

  local aliases
  aliases=$(extract_managed_ssh_aliases "$SSH_CONFIG")
  # Exact, ordered output: one alias per line, nothing else
  [ "$aliases" = "$(printf 'gh-one\ngh-two\ngh-three')" ]
  [ "$(echo "$aliases" | wc -l)" -eq 3 ]
}

@test "extract_managed_ssh_aliases returns empty when no managed block is present (issue #92)" {
  cat > "$SSH_CONFIG" <<EOF
Host unmanaged-host
  HostName example.com
  User git
EOF

  run extract_managed_ssh_aliases "$SSH_CONFIG"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "extract_managed_ssh_aliases returns empty for a missing config file (issue #92)" {
  run extract_managed_ssh_aliases "$HOME/.ssh/does-not-exist"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "extract_managed_ssh_aliases tolerates irregular whitespace inside the managed block (issue #92)" {
  {
    printf '%s\n' "$MARKER_START"
    printf '\tHost\tgh-tabbed\n'
    printf '   Host    gh-spaced\n'
    printf 'HostName not-a-host-alias\n'
    printf '# Host commented-out\n'
    printf 'Host gh-trailing extra words\n'
    printf '%s\n' "$MARKER_END"
  } > "$SSH_CONFIG"

  local aliases
  aliases=$(extract_managed_ssh_aliases "$SSH_CONFIG")
  # Only well-formed "Host <alias>" lines match, whatever the whitespace;
  # HostName/comment/trailing-word lines must not leak into the output.
  [ "$aliases" = "$(printf 'gh-tabbed\ngh-spaced')" ]
}

@test "extract_managed_ssh_aliases ignores Host lines outside the managed block (issue #92)" {
  cat > "$SSH_CONFIG" <<EOF
Host before-block
  HostName example.com
$MARKER_START
Host gh-inside
  HostName github.com
$MARKER_END
Host after-block
  HostName example.com
EOF

  local aliases
  aliases=$(extract_managed_ssh_aliases "$SSH_CONFIG")
  [ "$aliases" = "gh-inside" ]
}

@test "remove_managed_ssh_config warns about unknown aliases (issue #70)" {
  create_test_state
  save_state

  # Write a managed block with an alias not in config.json
  cat > "$SSH_CONFIG" <<EOF
$MARKER_START
# Managed by git-auto-switch - DO NOT EDIT

Host gh-personal
  HostName github.com
  User git
  IdentityFile ~/.ssh/id_personal
  IdentitiesOnly yes

Host gh-stale
  HostName github.com
  User git
  IdentityFile ~/.ssh/id_stale
  IdentitiesOnly yes

$MARKER_END
EOF

  # Non-interactive: should warn but proceed
  GAS_NO_PROMPT=true run remove_managed_ssh_config
  [ "$status" -eq 0 ]
  [[ "$output" == *"gh-stale"* ]]
  [[ "$output" == *"not in config.json"* ]]
  # Block should be removed
  run grep -q "$MARKER_START" "$SSH_CONFIG"
  [ "$status" -ne 0 ]
}

@test "extract_managed_git_workspaces lists gitdir paths from managed block (issue #70)" {
  cat > "$GIT_CONFIG" <<EOF
$user_section
$MARKER_START
[includeIf "gitdir:$HOME/workspace/personal/"]
  path = ~/.gitconfig-personal
[includeIf "gitdir:$HOME/workspace/old/"]
  path = ~/.gitconfig-old
$MARKER_END
EOF

  local ws
  ws=$(extract_managed_git_workspaces "$GIT_CONFIG")
  echo "$ws" | grep -q "workspace/personal"
  echo "$ws" | grep -q "workspace/old"
}

# --- Issue #105: the remove-path pre-edit backup must route through
# --- create_backup (owner-only 0600 under BACKUP_DIR, rotated by
# --- prune_backups), not a raw `cp "$CFG" "$CFG.bak"` that stayed
# --- world-readable next to the config and was never cleaned.

@test "remove_managed_git_includes routes its pre-remove backup through create_backup (issue #105)" {
  cat > "$GIT_CONFIG" <<EOF
[user]
  name = Existing User

$MARKER_START
[includeIf "gitdir:$HOME/workspace/old/"]
  path = $HOME/.gitconfig-old
$MARKER_END
EOF
  chmod 644 "$GIT_CONFIG"

  GAS_NO_PROMPT=true remove_managed_git_includes

  # No raw .bak copy beside the config
  [ ! -e "$GIT_CONFIG.bak" ]

  # The pre-remove copy lives under BACKUP_DIR, owner-only, and holds the
  # pre-remove content (managed block still present in the copy)
  local backup_file
  backup_file=$(find "$BACKUP_DIR" -name gitconfig -type f | head -1)
  [ -n "$backup_file" ]
  [ "$(file_mode "$backup_file")" = "600" ]
  grep -q "$MARKER_START" "$backup_file"

  # The managed block was still removed from the live config
  run grep -q "$MARKER_START" "$GIT_CONFIG"
  [ "$status" -ne 0 ]
  grep -q "Existing User" "$GIT_CONFIG"
}

@test "remove_managed_ssh_config routes its pre-remove backup through create_backup (issue #105)" {
  cat > "$SSH_CONFIG" <<EOF
Host existing-host
  HostName example.com

$MARKER_START
Host gh-old
  HostName github.com
$MARKER_END
EOF
  chmod 644 "$SSH_CONFIG"

  GAS_NO_PROMPT=true remove_managed_ssh_config

  # No raw .bak copy beside the config
  [ ! -e "$SSH_CONFIG.bak" ]

  # The pre-remove copy lives under BACKUP_DIR, owner-only, with the
  # pre-remove content
  local backup_file
  backup_file=$(find "$BACKUP_DIR" -name ssh_config -type f | head -1)
  [ -n "$backup_file" ]
  [ "$(file_mode "$backup_file")" = "600" ]
  grep -q "$MARKER_START" "$backup_file"

  # The managed block was still removed from the live config
  run grep -q "$MARKER_START" "$SSH_CONFIG"
  [ "$status" -ne 0 ]
  grep -q "existing-host" "$SSH_CONFIG"
}

@test "remove-path backups rotate out under GAS_BACKUP_KEEP (issue #105)" {
  # Seed old timestamped backup dirs (the prune_backups name format)
  local i d
  for i in 1 2 3 4 5; do
    printf -v d '2020010%d_000000' "$i"
    mkdir -p "$BACKUP_DIR/$d"
    echo "old" > "$BACKUP_DIR/$d/gitconfig"
  done
  cat > "$GIT_CONFIG" <<EOF
$MARKER_START
[includeIf "gitdir:$HOME/workspace/old/"]
  path = $HOME/.gitconfig-old
$MARKER_END
EOF

  GAS_BACKUP_KEEP=2 GAS_NO_PROMPT=true remove_managed_git_includes

  # The cap holds: the fresh pre-remove backup plus at most one old dir
  [ "$(ls -1 "$BACKUP_DIR" | grep -cE '^[0-9]{8}_[0-9]{6}$')" -le 2 ]
  # The newest backup (this run's) survives and is owner-only
  local newest
  newest=$(ls -1 "$BACKUP_DIR" | sort -r | head -1)
  [ -f "$BACKUP_DIR/$newest/gitconfig" ]
  [ "$(file_mode "$BACKUP_DIR/$newest/gitconfig")" = "600" ]
  [ ! -d "$BACKUP_DIR/20200101_000000" ]
}

# --- Issue #106 (F-BUG-010): the managed-block rewrite must be atomic and
# --- symlink-safe. These fixtures are the red-capable reproduction: they fail
# --- on the old `sed -i` + append code (the symlink is replaced by a plain
# --- file, a kill in the write window loses the block) and pass once the
# --- rewrite composes the full file into a same-directory temp, chmod 600,
# --- and renames once over the resolved target.
# --- Absence assertions use `run grep -q` + a status check, not `! grep`:
# --- under bats' errexit a `!`-inverted command never aborts the test
# --- (POSIX exempts it), so only a plain command or the body's last status
# --- can fail it.

@test "no sed -i remains on the managed-block rewrite paths (issue #106)" {
  run grep -n 'sed -i' "$PROJECT_ROOT/lib/applicators/ssh.sh"
  [ "$status" -ne 0 ]
  run grep -n 'sed -i' "$PROJECT_ROOT/lib/applicators/git.sh"
  [ "$status" -ne 0 ]
  run grep -n 'sed -i' "$PROJECT_ROOT/lib/core/utils.sh"
  [ "$status" -ne 0 ]
}

@test "remove_managed_ssh_config writes through a symlinked SSH config (issue #106)" {
  mkdir -p "$HOME/dotfiles"
  cat > "$HOME/dotfiles/ssh_config" <<EOF
Host existing-host
  HostName example.com

$MARKER_START
Host gh-old
  HostName github.com
$MARKER_END
EOF
  ln -s "$HOME/dotfiles/ssh_config" "$SSH_CONFIG"

  GAS_NO_PROMPT=true remove_managed_ssh_config

  # The link itself survives; the write landed on the resolved target
  [ -L "$SSH_CONFIG" ]
  [ "$(readlink "$SSH_CONFIG")" = "$HOME/dotfiles/ssh_config" ]
  run grep -q "$MARKER_START" "$HOME/dotfiles/ssh_config"
  [ "$status" -ne 0 ]
  grep -q "existing-host" "$HOME/dotfiles/ssh_config"
}

@test "remove_managed_git_includes writes through a symlinked gitconfig (issue #106)" {
  mkdir -p "$HOME/dotfiles"
  cat > "$HOME/dotfiles/gitconfig" <<EOF
[user]
  name = Existing User

$MARKER_START
[includeIf "gitdir:$HOME/workspace/old/"]
  path = $HOME/.gitconfig-old
$MARKER_END
EOF
  ln -s "$HOME/dotfiles/gitconfig" "$GIT_CONFIG"

  GAS_NO_PROMPT=true remove_managed_git_includes

  [ -L "$GIT_CONFIG" ]
  [ "$(readlink "$GIT_CONFIG")" = "$HOME/dotfiles/gitconfig" ]
  run grep -q "$MARKER_START" "$HOME/dotfiles/gitconfig"
  [ "$status" -ne 0 ]
  grep -q "Existing User" "$HOME/dotfiles/gitconfig"
}

@test "apply_ssh_config installs the new block through a symlink chain (issue #106)" {
  create_test_state
  mkdir -p "$HOME/dotfiles"
  cat > "$HOME/dotfiles/ssh_config" <<EOF
Host existing-host
  HostName example.com

$MARKER_START
Host gh-old
  HostName github.com
$MARKER_END
EOF
  # Chain: ~/.ssh/config -> dotfiles/ssh_link -> dotfiles/ssh_config
  ln -s "$HOME/dotfiles/ssh_config" "$HOME/dotfiles/ssh_link"
  ln -s "$HOME/dotfiles/ssh_link" "$SSH_CONFIG"

  GAS_NO_PROMPT=true apply_ssh_config

  [ -L "$SSH_CONFIG" ]
  [ -L "$HOME/dotfiles/ssh_link" ]
  grep -q "$MARKER_START" "$HOME/dotfiles/ssh_config"
  grep -q "Host gh-personal" "$HOME/dotfiles/ssh_config"
  run grep -q "gh-old" "$HOME/dotfiles/ssh_config"
  [ "$status" -ne 0 ]
  grep -q "existing-host" "$HOME/dotfiles/ssh_config"
  [ "$(file_mode "$HOME/dotfiles/ssh_config")" = "600" ]
}

@test "apply_git_config installs the new include block through a symlinked gitconfig (issue #106)" {
  create_test_state
  mkdir -p "$HOME/dotfiles"
  cat > "$HOME/dotfiles/gitconfig" <<EOF
[user]
  name = Existing User

$MARKER_START
[includeIf "gitdir:$HOME/workspace/old/"]
  path = $HOME/.gitconfig-old
$MARKER_END
EOF
  ln -s "$HOME/dotfiles/gitconfig" "$GIT_CONFIG"

  GAS_NO_PROMPT=true apply_git_config

  [ -L "$GIT_CONFIG" ]
  grep -q "$MARKER_START" "$HOME/dotfiles/gitconfig"
  grep -q "gitdir:$HOME/workspace/personal/" "$HOME/dotfiles/gitconfig"
  run grep -q "workspace/old" "$HOME/dotfiles/gitconfig"
  [ "$status" -ne 0 ]
  grep -q "Existing User" "$HOME/dotfiles/gitconfig"
}

@test "managed-block rewrite resolves a relative symlink target (issue #106)" {
  mkdir -p "$HOME/dotfiles"
  cat > "$HOME/dotfiles/ssh_config" <<EOF
$MARKER_START
Host gh-old
  HostName github.com
$MARKER_END
EOF
  # Relative target, resolved against the link's own directory ($HOME/.ssh)
  ln -s ../dotfiles/ssh_config "$SSH_CONFIG"

  GAS_NO_PROMPT=true remove_managed_ssh_config

  [ -L "$SSH_CONFIG" ]
  [ "$(readlink "$SSH_CONFIG")" = "../dotfiles/ssh_config" ]
  run grep -q "$MARKER_START" "$HOME/dotfiles/ssh_config"
  [ "$status" -ne 0 ]
}

@test "kill mid-rewrite leaves the previous managed block intact (issue #106)" {
  cat > "$SSH_CONFIG" <<EOF
Host existing-host
  HostName example.com

$MARKER_START
Host gh-old
  HostName github.com
$MARKER_END
EOF
  cp "$SSH_CONFIG" "$TEST_TEMP_DIR/ssh.before"

  # A mv stub that SIGKILLs its parent mid-rename simulates a crash inside
  # the write window: the rename never happens.
  mkdir -p "$TEST_TEMP_DIR/killbin"
  cat > "$TEST_TEMP_DIR/killbin/mv" <<'EOF'
#!/usr/bin/env bash
kill -9 "$PPID" 2>/dev/null
exit 1
EOF
  chmod +x "$TEST_TEMP_DIR/killbin/mv"

  run bash -c '
    export PATH="'"$TEST_TEMP_DIR"'/killbin:$PATH"
    source "'"$PROJECT_ROOT"'/lib/core/constants.sh"
    source "'"$PROJECT_ROOT"'/lib/core/logger.sh"
    source "'"$PROJECT_ROOT"'/lib/core/utils.sh"
    source "'"$PROJECT_ROOT"'/lib/state/state.sh"
    source "'"$PROJECT_ROOT"'/lib/state/account.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/ssh.sh"
    GAS_NO_PROMPT=true remove_managed_ssh_config
  '
  [ "$status" -ne 0 ]
  # Byte-identical: the previous managed block and all unmanaged content survive
  cmp -s "$TEST_TEMP_DIR/ssh.before" "$SSH_CONFIG"
}

@test "failed rewrite cleans up its temp file and keeps the previous block (issue #106)" {
  cat > "$SSH_CONFIG" <<EOF
Host existing-host
  HostName example.com

$MARKER_START
Host gh-old
  HostName github.com
$MARKER_END
EOF
  cp "$SSH_CONFIG" "$TEST_TEMP_DIR/ssh.before"

  # A mv stub that fails simulates the rename erroring out
  mkdir -p "$TEST_TEMP_DIR/failbin"
  cat > "$TEST_TEMP_DIR/failbin/mv" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$TEST_TEMP_DIR/failbin/mv"
  export PATH="$TEST_TEMP_DIR/failbin:$PATH"

  GAS_NO_PROMPT=true run remove_managed_ssh_config

  [ "$status" -ne 0 ]
  cmp -s "$TEST_TEMP_DIR/ssh.before" "$SSH_CONFIG"
  # No temp-file litter left behind in the config's directory
  [ -z "$(ls -A "$HOME/.ssh" | grep '^\.gas-managed\.')" ]
}

setup_atomic_helper_failure_fixture() {
  cat > "$SSH_CONFIG" <<EOF
Host existing-host
  HostName example.com

$MARKER_START
Host gh-old
  HostName github.com
$MARKER_END
EOF
  cp "$SSH_CONFIG" "$TEST_TEMP_DIR/ssh.before"
  ATOMIC_BLOCK="replacement block"
}

assert_no_gas_managed_temp() {
  local dir="$1"
  run find "$dir" -maxdepth 1 -name '.gas-managed.*' -print
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "atomic write rejects a symlink loop without replacing the original links (issue #167 AC2)" {
  mkdir -p "$HOME/dotfiles"
  ln -s "$HOME/dotfiles/loop-b" "$HOME/dotfiles/loop-a"
  ln -s "$HOME/dotfiles/loop-a" "$HOME/dotfiles/loop-b"
  ln -s "$HOME/dotfiles/loop-a" "$SSH_CONFIG"

  run atomic_write_managed_block "$SSH_CONFIG" "replacement block"

  [ "$status" -ne 0 ]
  [[ "$output" == *"Could not resolve $SSH_CONFIG (symlink loop?)"* ]]
  [ -L "$SSH_CONFIG" ]
  [ "$(readlink "$SSH_CONFIG")" = "$HOME/dotfiles/loop-a" ]
  [ "$(readlink "$HOME/dotfiles/loop-a")" = "$HOME/dotfiles/loop-b" ]
  [ "$(readlink "$HOME/dotfiles/loop-b")" = "$HOME/dotfiles/loop-a" ]
  assert_no_gas_managed_temp "$HOME/.ssh"
  assert_no_gas_managed_temp "$HOME/dotfiles"
}

@test "atomic write preserves the original when mktemp fails (issue #167)" {
  setup_atomic_helper_failure_fixture
  mkdir -p "$TEST_TEMP_DIR/failbin"
  cat > "$TEST_TEMP_DIR/failbin/mktemp" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$TEST_TEMP_DIR/failbin/mktemp"
  export PATH="$TEST_TEMP_DIR/failbin:$PATH"

  run atomic_write_managed_block "$SSH_CONFIG" "$ATOMIC_BLOCK"

  [ "$status" -ne 0 ]
  [[ "$output" == *"Could not create a temp file in $HOME/.ssh"* ]]
  cmp -s "$TEST_TEMP_DIR/ssh.before" "$SSH_CONFIG"
  assert_no_gas_managed_temp "$HOME/.ssh"
}

@test "atomic write cleans up and preserves the original when sed fails (issue #167)" {
  setup_atomic_helper_failure_fixture
  mkdir -p "$TEST_TEMP_DIR/failbin"
  cat > "$TEST_TEMP_DIR/failbin/sed" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$TEST_TEMP_DIR/failbin/sed"
  export PATH="$TEST_TEMP_DIR/failbin:$PATH"

  run atomic_write_managed_block "$SSH_CONFIG" "$ATOMIC_BLOCK"

  [ "$status" -ne 0 ]
  [[ "$output" == *"Could not read $SSH_CONFIG"* ]]
  cmp -s "$TEST_TEMP_DIR/ssh.before" "$SSH_CONFIG"
  assert_no_gas_managed_temp "$HOME/.ssh"
}

@test "atomic write cleans up and preserves the original when the block append fails (issue #167)" {
  setup_atomic_helper_failure_fixture
  ATOMIC_CONFIG="$SSH_CONFIG"
  export ATOMIC_CONFIG ATOMIC_BLOCK

  # printf is a Bash builtin, so a PATH stub cannot reach this branch. Fail
  # only the two-argument append of ATOMIC_BLOCK and delegate every other call.
  run bash -c '
    source "$1/lib/core/constants.sh"
    source "$1/lib/core/logger.sh"
    source "$1/lib/core/utils.sh"
    printf() {
      if [[ "$#" -eq 2 && "$1" == "%s\n" && "$2" == "$ATOMIC_BLOCK" ]]; then
        return 1
      fi
      builtin printf "$@"
    }
    atomic_write_managed_block "$ATOMIC_CONFIG" "$ATOMIC_BLOCK"
  ' _ "$PROJECT_ROOT"

  [ "$status" -ne 0 ]
  [[ "$output" == *"Could not compose the new managed block"* ]]
  cmp -s "$TEST_TEMP_DIR/ssh.before" "$SSH_CONFIG"
  assert_no_gas_managed_temp "$HOME/.ssh"
}

@test "atomic write cleans up and preserves the original when chmod fails (issue #167)" {
  setup_atomic_helper_failure_fixture
  mkdir -p "$TEST_TEMP_DIR/failbin"
  cat > "$TEST_TEMP_DIR/failbin/chmod" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x "$TEST_TEMP_DIR/failbin/chmod"
  export PATH="$TEST_TEMP_DIR/failbin:$PATH"

  run atomic_write_managed_block "$SSH_CONFIG" "$ATOMIC_BLOCK"

  [ "$status" -ne 0 ]
  [[ "$output" == *"Could not set permissions on the temp file"* ]]
  cmp -s "$TEST_TEMP_DIR/ssh.before" "$SSH_CONFIG"
  assert_no_gas_managed_temp "$HOME/.ssh"
}

# --- Issue #110 (F-CLEAN-003): named flag globals replace stringly params ---

@test "no function takes a stringly flag parameter anymore (issue #110, AC1)" {
  # AC1 grep guard: no positional parameter may default to a flag vocabulary
  # value, no "dry-run" string comparison may remain, and no flag may be read
  # straight from a positional arg.
  local hits
  hits=$(grep -rnE '\$\{[0-9]+:-"?(true|false|dry-run)"?\}' "$PROJECT_ROOT/lib/" || true)
  [ -z "$hits" ]
  hits=$(grep -rnE '(==|!=) "dry-run"' "$PROJECT_ROOT/lib/" || true)
  [ -z "$hits" ]
  hits=$(grep -rnE 'local (dry_run|no_prompt|no_passphrase|opt)="?\$[0-9]+"?' "$PROJECT_ROOT/lib/" || true)
  [ -z "$hits" ]
}

@test "flag globals are declared in constants.sh and set once via parse_flags (issue #110, AC1)" {
  local constants="$PROJECT_ROOT/lib/core/constants.sh"
  local common="$PROJECT_ROOT/lib/commands/common.sh"
  local apply="$PROJECT_ROOT/lib/commands/apply.sh"

  # Declared with set -u safe :- defaults (Bash 3.2 floor).
  grep -q 'GAS_NO_PROMPT="${GAS_NO_PROMPT:-false}"' "$constants"
  grep -q 'GAS_NO_PASSPHRASE="${GAS_NO_PASSPHRASE:-false}"' "$constants"
  grep -q 'GAS_DRY_RUN="${GAS_DRY_RUN:-false}"' "$constants"

  # Set once from the CLI flags in the shared parse_flags helper. Issue #112
  # moved the flag loop out of cmd_apply into lib/commands/common.sh, so the
  # file target follows the code; the assertions are identical in strength,
  # and cmd_apply is now pinned to route through the helper.
  grep -q 'GAS_NO_PASSPHRASE="true"' "$common"
  grep -q 'GAS_NO_PROMPT="true"' "$common"
  grep -q 'GAS_DRY_RUN="true"' "$common"
  grep -q 'parse_flags apply' "$apply"
}

@test "applicators read the flag globals set -u safe when the globals are unset (issue #110)" {
  # The entry script runs set -euo pipefail; the :- read-site guards must keep
  # every flag-reading function safe when the globals are unset entirely.
  run bash -c '
    set -u
    source "'"$PROJECT_ROOT"'/lib/core/constants.sh"
    source "'"$PROJECT_ROOT"'/lib/core/logger.sh"
    source "'"$PROJECT_ROOT"'/lib/core/utils.sh"
    source "'"$PROJECT_ROOT"'/lib/state/state.sh"
    source "'"$PROJECT_ROOT"'/lib/state/account.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/ssh.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/git.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/hooks.sh"
    source "'"$PROJECT_ROOT"'/lib/applicators/remotes.sh"
    unset GAS_NO_PROMPT GAS_NO_PASSPHRASE GAS_DRY_RUN
    gas_ssh_managed_block_precheck
    gas_git_managed_block_precheck
    echo "PRECHECKS_OK"
  '
  [ "$status" -eq 0 ]
  [[ "$output" == *"PRECHECKS_OK"* ]]
  [[ "$output" != *"unbound variable"* ]]
}
