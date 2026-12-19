#!/usr/bin/env bats

load test_helper

@test "expand_path expands tilde" {
  local result
  result=$(expand_path "~/test")
  [ "$result" = "$HOME/test" ]
}

@test "expand_path handles absolute paths" {
  local result
  result=$(expand_path "/absolute/path")
  [ "$result" = "/absolute/path" ]
}

@test "expand_path strips a trailing slash" {
  local result
  result=$(expand_path "$HOME/workspace/")
  [ "$result" = "$HOME/workspace" ]
}

@test "expand_path strips repeated trailing slashes" {
  local result
  result=$(expand_path "$HOME/workspace///")
  [ "$result" = "$HOME/workspace" ]
}

@test "expand_path keeps the root slash" {
  local result
  result=$(expand_path "/")
  [ "$result" = "/" ]
}

@test "expand_path expands tilde and strips trailing slash together" {
  local result
  result=$(expand_path "~/workspace/")
  [ "$result" = "$HOME/workspace" ]
}

@test "expand_path leaves a mid-path tilde literal" {
  local result
  result=$(expand_path "/data/~archive")
  [ "$result" = "/data/~archive" ]
}

@test "physical_path resolves a symlinked prefix to the physical path (issue #93)" {
  local link="$TEST_TEMP_DIR/link"
  ln -s "$HOME" "$link"
  local result
  result=$(physical_path "$link/workspace")
  [ "$result" = "$(cd "$HOME/workspace" && pwd -P)" ]
}

@test "physical_path resolves a symlinked HOME prefix like macOS /var vs /private/var (issue #93)" {
  local real_base="$TEST_TEMP_DIR/realhome"
  mkdir -p "$real_base/workspace"
  local link_base="$TEST_TEMP_DIR/linkhome"
  ln -s "$real_base" "$link_base"
  local result
  result=$(physical_path "$link_base/workspace")
  [ "$result" = "$(cd "$real_base/workspace" && pwd -P)" ]
}

@test "physical_path returns the input unchanged when the path does not exist" {
  local result
  result=$(physical_path "$TEST_TEMP_DIR/no/such/dir")
  [ "$result" = "$TEST_TEMP_DIR/no/such/dir" ]
}

@test "physical_path keeps an already-physical path unchanged" {
  local result
  result=$(physical_path "$HOME/workspace")
  [ "$result" = "$(cd "$HOME/workspace" && pwd -P)" ]
}

@test "validate_email accepts valid emails" {
  run validate_email "user@example.com"
  [ "$status" -eq 0 ]

  run validate_email "user.name+tag@sub.domain.com"
  [ "$status" -eq 0 ]
}

@test "validate_email rejects invalid emails" {
  run validate_email "not-an-email"
  [ "$status" -eq 1 ]

  run validate_email "@missing-local.com"
  [ "$status" -eq 1 ]

  run validate_email "missing@domain"
  [ "$status" -eq 1 ]
}

@test "validate_ssh_alias accepts valid aliases" {
  run validate_ssh_alias "gh-work"
  [ "$status" -eq 0 ]

  run validate_ssh_alias "github_personal"
  [ "$status" -eq 0 ]
}

@test "validate_ssh_alias rejects invalid aliases" {
  run validate_ssh_alias "123invalid"
  [ "$status" -eq 1 ]

  run validate_ssh_alias "has spaces"
  [ "$status" -eq 1 ]
}

@test "generate_id creates safe ID from label" {
  local result
  result=$(generate_id "Work Account")
  [ "$result" = "work-account" ]

  result=$(generate_id "Personal GitHub")
  [ "$result" = "personal-github" ]
}

@test "create_backup keeps backup dir and copies owner-only" {
  echo "user.email=x@y.z" > "$HOME/.gitconfig"
  create_backup "$HOME/.gitconfig" "gitconfig"

  local backup_dir
  backup_dir=$(find "$BACKUP_DIR" -mindepth 1 -maxdepth 1 -type d | head -1)
  [ -n "$backup_dir" ]
  [ "$(file_mode "$backup_dir")" = "700" ]
  [ "$(file_mode "$backup_dir/gitconfig")" = "600" ]
}

@test "create_backup caps timestamped backups to GAS_BACKUP_KEEP, newest kept (issue #125)" {
  local i d
  for i in {1..10}; do
    printf -v d '20200101_%06d' "$i"
    mkdir -p "$BACKUP_DIR/$d"
  done

  echo "user.email=x@y.z" > "$HOME/.gitconfig"
  GAS_BACKUP_KEEP=3 create_backup "$HOME/.gitconfig" "gitconfig"

  [ "$(ls -1 "$BACKUP_DIR" | grep -cE '^[0-9]{8}_[0-9]{6}$')" -eq 3 ]
  # The just-written backup is the newest and survives the cap.
  local newest
  newest=$(ls -1 "$BACKUP_DIR" | sort -r | head -1)
  [ -f "$BACKUP_DIR/$newest/gitconfig" ]
  [ ! -d "$BACKUP_DIR/20200101_000001" ]
}

@test "prune_backups defaults to keeping the newest 10 backups (issue #125)" {
  local i d
  for i in {1..12}; do
    printf -v d '20200101_%06d' "$i"
    mkdir -p "$BACKUP_DIR/$d"
  done

  prune_backups

  [ "$(ls -1 "$BACKUP_DIR" | grep -cE '^[0-9]{8}_[0-9]{6}$')" -eq 10 ]
  [ -d "$BACKUP_DIR/20200101_000012" ]
  [ ! -d "$BACKUP_DIR/20200101_000001" ]
}

@test "prune_backups leaves non-timestamp entries untouched (issue #125)" {
  mkdir -p "$BACKUP_DIR/20200101_000001" "$BACKUP_DIR/20200101_000002"
  echo "keep me" > "$BACKUP_DIR/README"
  mkdir -p "$BACKUP_DIR/not-a-timestamp"

  GAS_BACKUP_KEEP=1 prune_backups

  [ -f "$BACKUP_DIR/README" ]
  [ -d "$BACKUP_DIR/not-a-timestamp" ]
  [ "$(ls -1 "$BACKUP_DIR" | grep -cE '^[0-9]{8}_[0-9]{6}$')" -eq 1 ]
}

@test "cleanup_legacy_config_backups removes planted legacy .bak copies (issue #160)" {
  echo "user.email=x@y.z" > "$GIT_CONFIG"
  echo "Host gh-stale" > "$SSH_CONFIG"
  # Simulate the pre-#159 raw cp: a world-readable copy beside the original.
  cp "$GIT_CONFIG" "$GIT_CONFIG.bak"
  cp "$SSH_CONFIG" "$SSH_CONFIG.bak"
  chmod 644 "$GIT_CONFIG.bak" "$SSH_CONFIG.bak"

  run cleanup_legacy_config_backups
  [ "$status" -eq 0 ]
  [ ! -e "$GIT_CONFIG.bak" ]
  [ ! -e "$SSH_CONFIG.bak" ]
  # The originals are untouched.
  [ -f "$GIT_CONFIG" ]
  [ -f "$SSH_CONFIG" ]
  [[ "$output" == *"Removed legacy world-readable backup copy"* ]]
}

@test "cleanup_legacy_config_backups is a silent no-op when no legacy copy exists (issue #160)" {
  run cleanup_legacy_config_backups
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "cleanup_legacy_config_backups leaves other .bak files and directories untouched (issue #160)" {
  echo "keep" > "$HOME/notes.bak"
  echo "keep" > "$GIT_CONFIG.bak.old"
  mkdir -p "$SSH_CONFIG.bak"

  run cleanup_legacy_config_backups
  [ "$status" -eq 0 ]
  [ -f "$HOME/notes.bak" ]
  [ -f "$GIT_CONFIG.bak.old" ]
  [ -d "$SSH_CONFIG.bak" ]
}
