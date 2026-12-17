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
  ! grep -q "gh-old" "$SSH_CONFIG"
  ! grep -q "$MARKER_START" "$SSH_CONFIG"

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
  run remove_managed_ssh_config "true"
  [ "$status" -eq 0 ]
  [[ "$output" == *"gh-stale"* ]]
  [[ "$output" == *"not in config.json"* ]]
  # Block should be removed
  ! grep -q "$MARKER_START" "$SSH_CONFIG"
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
