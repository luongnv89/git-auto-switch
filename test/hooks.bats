#!/usr/bin/env bats

load test_helper

@test "generate_pre_commit_hook contains correct config path" {
  local hook_content
  hook_content=$(generate_pre_commit_hook)

  echo "$hook_content" | grep -q "CONFIG_FILE="
  echo "$hook_content" | grep -q ".git-auto-switch/config.json"
}

@test "generate_pre_commit_hook checks workspaces array" {
  local hook_content
  hook_content=$(generate_pre_commit_hook)

  # Should use .workspaces[] not .workspace
  echo "$hook_content" | grep -q ".workspaces\[\]"
}

@test "generate_pre_commit_hook mirrors expand_path canonicalization" {
  local hook_content
  hook_content=$(generate_pre_commit_hook)

  # The standalone hook cannot call expand_path; it must embed the same
  # canonicalization in bash: anchored leading ~ -> $HOME, trailing slashes
  # stripped — plus physical_path's symlink resolution (pwd -P) on both sides
  # of the workspace comparison (issue #93, macOS /var vs /private/var).
  printf '%s\n' "$hook_content" | grep -qF 'workspace="${workspace/#\~/$HOME}"'
  printf '%s\n' "$hook_content" | grep -qF 'while [[ "$workspace" == */ && "$workspace" != "/" ]]; do'
  printf '%s\n' "$hook_content" | grep -qF 'workspace="${workspace%/}"'
  printf '%s\n' "$hook_content" | grep -qF 'physical_path() {'
  printf '%s\n' "$hook_content" | grep -q 'pwd -P'
  printf '%s\n' "$hook_content" | grep -qF 'repo_path=$(physical_path "$repo_path")'
  printf '%s\n' "$hook_content" | grep -qF 'workspace=$(physical_path "$workspace")'
}

@test "generate_pre_commit_hook exits 0 for unmanaged repos" {
  local hook_content
  hook_content=$(generate_pre_commit_hook)

  # Check for early exit when no matching workspace
  echo "$hook_content" | grep -q 'if \[\[ -z "\$expected_email" \]\]'
  echo "$hook_content" | grep -q "exit 0"
}

@test "apply_pre_commit_hook creates executable hook" {
  create_test_state

  apply_pre_commit_hook

  # Check hook exists
  [ -f "$HOOKS_DIR/pre-commit" ]

  # Check hook is executable
  [ -x "$HOOKS_DIR/pre-commit" ]
}

@test "apply_pre_commit_hook replaces existing hooks" {
  create_test_state

  # Create existing hook
  mkdir -p "$HOOKS_DIR"
  echo '#!/bin/bash' > "$HOOKS_DIR/pre-commit"
  echo 'echo "existing hook"' >> "$HOOKS_DIR/pre-commit"

  apply_pre_commit_hook

  # Check hook still exists and is our managed version
  [ -f "$HOOKS_DIR/pre-commit" ]
  grep -q "git-auto-switch" "$HOOKS_DIR/pre-commit"
}

# --- Issue #73: chained hooks and hooksPath warning ---

@test "generate_chained_hook produces a wrapper for the given hook type (issue #73)" {
  local content
  content=$(generate_chained_hook "pre-push")
  echo "$content" | grep -q "pre-push"
  echo "$content" | grep -q "REPO_HOOK"
  # Must resolve the repo hook via --git-dir (ignores core.hooksPath), never
  # --git-path (which would honor core.hooksPath and miss .git/hooks).
  echo "$content" | grep -q 'git rev-parse --git-dir'
  run grep -q 'git rev-parse --git-path' <<< "$content"
  [ "$status" -ne 0 ]
}

@test "generate_chained_hook never executes itself (no self-recursion, issue #73)" {
  local content
  content=$(generate_chained_hook "pre-push")
  # The wrapper installed at $HOOKS_DIR/<type> must not call
  # "$GAS_HOOKS_DIR/$hook_type" (that would be itself -> infinite recursion).
  run grep -q 'GAS_HOOKS_DIR' <<< "$content"
  [ "$status" -ne 0 ]
  # ...and must guard the repo hook against being $0.
  echo "$content" | grep -q '"\$REPO_HOOK" != "\$0"'
}

@test "generate_pre_commit_hook chains to the repo's own pre-commit (issue #73)" {
  local content
  content=$(generate_pre_commit_hook)
  echo "$content" | grep -q 'run_repo_hook'
  echo "$content" | grep -q 'git rev-parse --git-dir)/hooks/pre-commit'
  echo "$content" | grep -q '"\$repo_hook" != "\$0"'
}

@test "apply_pre_commit_hook also installs pre-push and commit-msg chained hooks (issue #73)" {
  create_test_state

  apply_pre_commit_hook

  [ -x "$HOOKS_DIR/pre-push" ]
  [ -x "$HOOKS_DIR/commit-msg" ]
  grep -q "pre-push" "$HOOKS_DIR/pre-push"
  grep -q "commit-msg" "$HOOKS_DIR/commit-msg"
}

@test "configure_global_hooks keeps an existing hooksPath in non-interactive mode (issue #73)" {
  git config --global core.hooksPath "/some/other/path"

  run configure_global_hooks
  [ "$status" -eq 0 ]
  [[ "$output" == *"Existing global core.hooksPath"* ]]
  [[ "$output" == *"/some/other/path"* ]]
  # Non-interactive: the pre-existing value must NOT be replaced without agreement
  [ "$(git config --global core.hooksPath)" = "/some/other/path" ]
}

@test "configure_global_hooks sets hooksPath when none exists (issue #73)" {
  git config --global --unset core.hooksPath 2>/dev/null || true

  run configure_global_hooks
  [ "$status" -eq 0 ]
  [ "$(git config --global core.hooksPath)" = "$HOOKS_DIR" ]
}

# --- Issue #73 criterion 5: execute hooks in a real repo, inside and
# --- outside a workspace (AC73-1..5 regression coverage) ---

# Create a real git repo with an executable own hook that touches $2.
setup_repo_with_own_hook() {
  local repo_path="$1" hook_type="$2" marker="$3"
  mkdir -p "$repo_path"
  git init -q "$repo_path"
  printf '#!/usr/bin/env bash\ntouch "%s"\n' "$marker" > "$repo_path/.git/hooks/$hook_type"
  chmod +x "$repo_path/.git/hooks/$hook_type"
}

@test "chained pre-push wrapper runs the repo's own pre-push without recursion (issue #73)" {
  create_test_state
  apply_pre_commit_hook

  local repo="$HOME/workspace/personal/repo"
  local marker="$TEST_TEMP_DIR/repo-pre-push-ran"
  setup_repo_with_own_hook "$repo" "pre-push" "$marker"

  cd "$repo"
  # Completes (no infinite self-recursion) and the repo hook ran.
  run assert_completes_within 10 "$HOOKS_DIR/pre-push"
  [ "$status" -eq 0 ]
  [ -f "$marker" ]
}

@test "chained commit-msg wrapper runs the repo's own commit-msg without recursion (issue #73)" {
  create_test_state
  apply_pre_commit_hook

  local repo="$HOME/workspace/personal/repo"
  local marker="$TEST_TEMP_DIR/repo-commit-msg-ran"
  setup_repo_with_own_hook "$repo" "commit-msg" "$marker"

  cd "$repo"
  run assert_completes_within 10 "$HOOKS_DIR/commit-msg" .git/COMMIT_EDITMSG
  [ "$status" -eq 0 ]
  [ -f "$marker" ]
}

@test "gas pre-commit runs the repo's own pre-commit inside a workspace (issue #73)" {
  create_test_state
  save_state
  apply_pre_commit_hook

  local repo="$HOME/workspace/personal/repo"
  local marker="$TEST_TEMP_DIR/repo-pre-commit-ran"
  setup_repo_with_own_hook "$repo" "pre-commit" "$marker"
  # Correct email for the workspace account -> gas check passes, then chains
  git -C "$repo" config user.email "john@personal.com"

  cd "$repo"
  run "$HOOKS_DIR/pre-commit"
  [ "$status" -eq 0 ]
  [ -f "$marker" ]
}

@test "gas pre-commit still runs the repo's own pre-commit outside any workspace (issue #73)" {
  create_test_state
  save_state
  apply_pre_commit_hook

  local repo="$HOME/outside/repo"
  local marker="$TEST_TEMP_DIR/outside-pre-commit-ran"
  setup_repo_with_own_hook "$repo" "pre-commit" "$marker"
  git -C "$repo" config user.email "someone@example.com"

  cd "$repo"
  run "$HOOKS_DIR/pre-commit"
  [ "$status" -eq 0 ]
  [ -f "$marker" ]
}

@test "gas pre-commit blocks a wrong email before chaining (issue #73)" {
  create_test_state
  save_state
  apply_pre_commit_hook

  local repo="$HOME/workspace/personal/repo"
  local marker="$TEST_TEMP_DIR/should-not-run"
  setup_repo_with_own_hook "$repo" "pre-commit" "$marker"
  git -C "$repo" config user.email "wrong@example.com"

  cd "$repo"
  run "$HOOKS_DIR/pre-commit"
  [ "$status" -eq 1 ]
  [[ "$output" == *"identity mismatch"* ]]
  [ ! -f "$marker" ]
}

# --- Issue #93: a symlinked path prefix (macOS $HOME=/var/folders/... vs
# --- git's physical /private/var/folders/...) must not break the match ---

@test "gas pre-commit blocks a wrong email when the workspace sits behind a symlinked prefix (issue #93)" {
  local link="$TEST_TEMP_DIR/link"
  ln -s "$HOME" "$link"
  init_state
  add_account "$(account_json \
    --arg id "personal" --arg name "Personal" --arg ssh_alias "gh-personal" \
    --arg ssh_key_path "$HOME/.ssh/id_personal" \
    --argjson workspaces '["'"$link"'/workspace/personal"]' \
    --arg git_name "John Doe" --arg git_email "john@personal.com")"
  save_state
  apply_pre_commit_hook

  local repo="$HOME/workspace/personal/repo"
  local marker="$TEST_TEMP_DIR/should-not-run-symlink"
  setup_repo_with_own_hook "$repo" "pre-commit" "$marker"
  git -C "$repo" config user.email "wrong@example.com"

  cd "$repo"
  # git rev-parse --show-toplevel resolves the physical path while the stored
  # workspace goes through the symlink — the match must still hold.
  run "$HOOKS_DIR/pre-commit"
  [ "$status" -eq 1 ]
  [[ "$output" == *"identity mismatch"* ]]
  [ ! -f "$marker" ]
}

@test "gas pre-commit chains to the repo hook with the right email behind a symlinked prefix (issue #93)" {
  local link="$TEST_TEMP_DIR/link"
  ln -s "$HOME" "$link"
  init_state
  add_account "$(account_json \
    --arg id "personal" --arg name "Personal" --arg ssh_alias "gh-personal" \
    --arg ssh_key_path "$HOME/.ssh/id_personal" \
    --argjson workspaces '["'"$link"'/workspace/personal"]' \
    --arg git_name "John Doe" --arg git_email "john@personal.com")"
  save_state
  apply_pre_commit_hook

  local repo="$HOME/workspace/personal/repo"
  local marker="$TEST_TEMP_DIR/repo-pre-commit-ran-symlink"
  setup_repo_with_own_hook "$repo" "pre-commit" "$marker"
  git -C "$repo" config user.email "john@personal.com"

  cd "$repo"
  run "$HOOKS_DIR/pre-commit"
  [ "$status" -eq 0 ]
  [ -f "$marker" ]
}

# --- Cycle 2: no_prompt threading (R4-yes) and preserved hooksPath in validate ---

@test "configure_global_hooks with GAS_NO_PROMPT=true keeps an existing hooksPath without prompting (issue #73)" {
  git config --global core.hooksPath "/some/other/path"

  # Issue #110: non-interactive comes from the GAS_NO_PROMPT named global.
  GAS_NO_PROMPT=true run configure_global_hooks
  [ "$status" -eq 0 ]
  [[ "$output" == *"Existing global core.hooksPath"* ]]
  [ "$(git config --global core.hooksPath)" = "/some/other/path" ]
}

@test "validate_hook accepts a user-preserved hooksPath other than HOOKS_DIR (issue #73)" {
  create_test_state
  apply_pre_commit_hook
  git config --global core.hooksPath "/some/other/path"

  run validate_hook
  [ "$status" -eq 0 ]
  [[ "$output" == *"preserved"* ]]
}

@test "validate_hook still errors when global hooksPath is unset (issue #73)" {
  create_test_state
  apply_pre_commit_hook
  git config --global --unset core.hooksPath 2>/dev/null || true

  run validate_hook
  [ "$status" -ne 0 ]
  [[ "$output" == *"Global hooks path not configured"* ]]
}
