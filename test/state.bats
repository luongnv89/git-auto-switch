#!/usr/bin/env bats

load test_helper

@test "init_state creates valid state" {
  init_state

  # Check version is set
  local version
  version=$(echo "$STATE_JSON" | jq -r '.version')
  [ "$version" = "$GAS_VERSION" ]

  # Check accounts is empty array
  local account_count
  account_count=$(echo "$STATE_JSON" | jq '.accounts | length')
  [ "$account_count" -eq 0 ]
}

@test "add_account adds account to state" {
  init_state

  add_account "$(account_json \
    --arg id "work" --arg name "Work Account" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"

  local account_count
  account_count=$(get_account_count)
  [ "$account_count" -eq 1 ]

  # Check account details
  local account
  account=$(get_account "work")
  [ "$(echo "$account" | jq -r '.name')" = "Work Account" ]
  [ "$(echo "$account" | jq -r '.git_email')" = "john@work.com" ]
  [ "$(echo "$account" | jq -r '.workspaces[0]')" = "$HOME/workspace/work" ]
}

@test "account_exists returns true for existing account" {
  create_test_state

  run account_exists "personal"
  [ "$status" -eq 0 ]
}

@test "account_exists returns false for non-existing account" {
  create_test_state

  run account_exists "nonexistent"
  [ "$status" -eq 1 ]
}

@test "remove_account removes account from state" {
  create_test_state

  # Add another account
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"

  local initial_count
  initial_count=$(get_account_count)
  [ "$initial_count" -eq 2 ]

  remove_account "personal"

  local final_count
  final_count=$(get_account_count)
  [ "$final_count" -eq 1 ]

  run account_exists "personal"
  [ "$status" -eq 1 ]
}

@test "validate_state passes for valid state" {
  create_test_state

  run validate_state
  [ "$status" -eq 0 ]
}

@test "validate_state fails for duplicate IDs" {
  init_state

  # Manually add duplicate IDs
  STATE_JSON=$(echo "$STATE_JSON" | jq '.accounts = [
    {"id": "dup", "name": "First", "ssh_alias": "gh-1", "workspaces": ["~/w1"], "git_email": "a@a.com"},
    {"id": "dup", "name": "Second", "ssh_alias": "gh-2", "workspaces": ["~/w2"], "git_email": "b@b.com"}
  ]')

  run validate_state
  [ "$status" -eq 1 ]
  [[ "$output" == *"Duplicate account ID: dup"* ]]
}

@test "validate_state fails for duplicate SSH aliases" {
  init_state

  # Same alias on two otherwise-distinct accounts (issue #113: pins the shared
  # duplicate helper's alias path, which the status-only tests cannot tell
  # apart from the ID path)
  STATE_JSON=$(echo "$STATE_JSON" | jq '.accounts = [
    {"id": "a1", "name": "First", "ssh_alias": "gh-same", "workspaces": ["~/w1"], "git_email": "a@a.com"},
    {"id": "a2", "name": "Second", "ssh_alias": "gh-same", "workspaces": ["~/w2"], "git_email": "b@b.com"}
  ]')

  run validate_state
  [ "$status" -eq 1 ]
  [[ "$output" == *"Duplicate SSH alias: gh-same"* ]]
}

@test "save_state and load_state round-trip" {
  create_test_state
  save_state

  # Reset state
  STATE_JSON=""

  # Load state
  load_state

  local account_count
  account_count=$(get_account_count)
  [ "$account_count" -eq 1 ]

  local account
  account=$(get_account "personal")
  [ "$(echo "$account" | jq -r '.git_email')" = "john@personal.com" ]
}

@test "parse_account_fields projects all fields in one call (F-PERF-001)" {
  create_test_state

  local account
  account=$(get_account_by_index 0)
  parse_account_fields "$account"

  [ "$ACCT_ID" = "personal" ]
  [ "$ACCT_NAME" = "Personal" ]
  [ "$ACCT_SSH_ALIAS" = "gh-personal" ]
  [ "$ACCT_SSH_KEY_PATH" = "$HOME/.ssh/id_personal" ]
  [ "$ACCT_GIT_NAME" = "John Doe" ]
  [ "$ACCT_GIT_EMAIL" = "john@personal.com" ]
  [ "${#ACCT_WORKSPACES[@]}" -eq 1 ]
  [ "${ACCT_WORKSPACES[0]}" = "$HOME/workspace/personal" ]
}

@test "read_account_fields projects .accounts[index] in one call (F-PERF-001)" {
  create_test_state

  read_account_fields 0

  [ "$ACCT_ID" = "personal" ]
  [ "$ACCT_SSH_ALIAS" = "gh-personal" ]
  [ "$ACCT_GIT_EMAIL" = "john@personal.com" ]
  [ "${#ACCT_WORKSPACES[@]}" -eq 1 ]
  [ "${ACCT_WORKSPACES[0]}" = "$HOME/workspace/personal" ]
}

@test "account projection round-trips control bytes and literal escapes (F-PERF-004)" {
  init_state
  local tricky_name=$'Line 1\nLine 2 \\u001f \\x1f \\c \x1f'
  local tricky_workspace=$'/tmp/one\ntwo \\x1e \x1e'
  STATE_JSON=$(echo "$STATE_JSON" | jq --arg name "$tricky_name" --arg workspace "$tricky_workspace" \
    '.accounts = [{id: "t", name: $name, ssh_alias: "gh-t", workspaces: [$workspace]}]')

  local account
  account=$(get_account_by_index 0)
  parse_account_fields "$account"

  [ "$ACCT_NAME" = "$tricky_name" ]
  [ "${#ACCT_WORKSPACES[@]}" -eq 1 ]
  [ "${ACCT_WORKSPACES[0]}" = "$tricky_workspace" ]
}

@test "read_account_fields reuses a projection only for identical state (F-PERF-004)" {
  create_test_state
  setup_jq_stub
  export PATH="$STUB_BIN:$PATH"
  export JQ_CALLS_LOG

  read_account_fields 0
  read_account_fields 0
  [ "$(jq_projection_count)" -eq 1 ]

  STATE_JSON=$(echo "$STATE_JSON" | jq '.accounts[0].name = "Changed"')
  read_account_fields 0
  [ "$ACCT_NAME" = "Changed" ]
  [ "$(jq_projection_count)" -eq 2 ]

  read_account_fields 0
  [ "$(jq_projection_count)" -eq 2 ]
}

@test "jq stub logs direct sourced-function calls without JQ_CALLS_LOG in env (issue #150)" {
  create_test_state
  setup_jq_stub
  export PATH="$STUB_BIN:$PATH"

  # PATH prefix only: the helper sets JQ_CALLS_LOG but nothing exports it or
  # passes it through env, so the stub must log every call from the path baked
  # into it at creation time (issue #150).
  read_account_fields 0
  [ "$(jq_call_count)" -eq 1 ]
  [ "$(jq_projection_count)" -eq 1 ]

  # A second call on changed state is a fresh projection and logs again.
  STATE_JSON=$(echo "$STATE_JSON" | jq '.accounts[0].name = "Changed"')
  read_account_fields 0
  [ "$ACCT_NAME" = "Changed" ]
  [ "$(jq_call_count)" -eq 3 ]
  [ "$(jq_projection_count)" -eq 2 ]
}

@test "read_account_fields rejects a non-numeric cache index (F-PERF-004)" {
  create_test_state
  setup_jq_stub
  export PATH="$STUB_BIN:$PATH"
  export JQ_CALLS_LOG

  run read_account_fields invalid
  [ "$status" -ne 0 ]
  [ "$(jq_projection_count)" -eq 0 ]
}

@test "read_account_fields rejects an out-of-range cache index (F-PERF-004)" {
  create_test_state
  setup_jq_stub
  export PATH="$STUB_BIN:$PATH"
  export JQ_CALLS_LOG

  # Not `run`: bats run executes the command in a subshell, which would
  # make the cache assertion below vacuous. `|| rc=$?` keeps the call in
  # this shell — the same errexit-exempt context `!` gave it — and the
  # status check fails the test mid-body when the call unexpectedly succeeds.
  local rc=0
  read_account_fields 99 || rc=$?
  [ "$rc" -ne 0 ]
  [ -z "${GAS_ACCOUNT_PROJECTION_CACHE[99]+cached}" ]
}

@test "parse_account_fields keeps empty fields and multiple workspaces" {
  init_state
  STATE_JSON=$(echo "$STATE_JSON" | jq '.accounts = [
    {"id": "t", "name": "T", "ssh_alias": "gh-t", "workspaces": ["~/w1", "~/w2"]}
  ]')

  local account
  account=$(get_account_by_index 0)
  parse_account_fields "$account"

  # Missing scalar fields come back empty without shifting positions
  [ "$ACCT_ID" = "t" ]
  [ -z "$ACCT_SSH_KEY_PATH" ]
  [ -z "$ACCT_GIT_NAME" ]
  [ -z "$ACCT_GIT_EMAIL" ]
  [ "${#ACCT_WORKSPACES[@]}" -eq 2 ]
  [ "${ACCT_WORKSPACES[1]}" = "~/w2" ]
}

@test "update_account writes workspaces as a JSON array (F-BUG-002)" {
  create_test_state

  update_account "personal" "workspaces" '["~/new1","~/new2"]'

  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].workspaces | type')" = "array" ]
  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].workspaces[1]')" = "~/new2" ]
}

@test "update_account rejects non-allowlisted fields (F-BUG-002)" {
  create_test_state

  run update_account "personal" "evil_field" "pwned"
  [ "$status" -eq 1 ]
  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].evil_field // "<absent>"')" = "<absent>" ]

  # The lookup key itself is not writable either
  run update_account "personal" "id" "renamed"
  [ "$status" -eq 1 ]
}

@test "update_account rejects a non-array workspaces value (F-BUG-002)" {
  create_test_state

  run update_account "personal" "workspaces" '"~/not-an-array"'
  [ "$status" -eq 1 ]
  # Original array untouched after the rejected write
  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].workspaces[0]')" = "$HOME/workspace/personal" ]
}

@test "update_account updates scalar fields as strings" {
  create_test_state

  update_account "personal" "git_email" "new@personal.com"
  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].git_email')" = "new@personal.com" ]
  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].git_email | type')" = "string" ]
}

@test "account ID containing double-quote round-trips (F-BUG-001)" {
  init_state
  # Bypass add_account validation (IDs are alphanumeric-only at write
  # time) since the state file is hand-editable; lookups must still cope.
  local evil_id='we"ird'
  STATE_JSON=$(echo "$STATE_JSON" | jq --arg id "$evil_id" \
    '.accounts += [{id: $id, name: "Evil", ssh_alias: "gh-evil", ssh_key_path: "/tmp/id_evil", workspaces: ["/tmp/w"], git_name: "E", git_email: "e@e.com"}]')

  run account_exists "$evil_id"
  [ "$status" -eq 0 ]

  local account
  account=$(get_account "$evil_id")
  [ "$(echo "$account" | jq -r '.id')" = "$evil_id" ]

  # A non-matching ID containing a quote must not match or break the query
  run account_exists 'no"pe'
  [ "$status" -eq 1 ]

  [ -z "$(get_account 'no"pe')" ]
}

# --- Non-interactive safety (issue #29) ---

@test "prompt_account_info skips the live SSH auth test on a non-TTY stdin" {
  init_state
  # An existing key is what triggers the ssh -T auth check.
  ssh-keygen -t ed25519 -f "$HOME/.ssh/id_ed25519" -N "" -C "test@example.com" -q
  mkdir -p "$HOME/workspace/scripted"

  # Even if reached, a stubbed ssh can never block (mimics GitHub's rc=1
  # "successfully authenticated" so a regression still terminates).
  ssh() { echo "stub: successfully authenticated"; return 1; }

  local answers="$TEST_TEMP_DIR/answers.txt"
  printf 'scripted\n\n\n\n%s\nScripted User\nscripted@example.com\n' \
    "$HOME/.ssh/id_ed25519" > "$answers"

  run prompt_account_info < "$answers"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipping SSH authentication test"* ]]
  [[ "$output" != *"Testing SSH authentication with GitHub"* ]]
}

@test "save_state enforces owner-only permissions on state dir and config" {
  create_test_state
  save_state

  [ "$(file_mode "$CONFIG_DIR")" = "700" ]
  [ "$(file_mode "$CONFIG_FILE")" = "600" ]
}

# --- Issue #94: schema/type validation at load + validated updates ---------

@test "load_state rejects a typed-wrong field with a clear message" {
  init_state
  STATE_JSON=$(echo "$STATE_JSON" | jq '.accounts = {}')
  echo "$STATE_JSON" > "$CONFIG_FILE"

  run load_state
  [ "$status" -ne 0 ]
  [[ "$output" == *"accounts: expected an array, got object"* ]]
  [[ "$output" == *"Invalid state schema"* ]]
}

@test "load_state rejects a missing required field with a clear message" {
  init_state
  STATE_JSON=$(echo "$STATE_JSON" | jq '.accounts = [
    {"id": "t", "name": "T", "ssh_alias": "gh-t", "workspaces": ["/tmp/w"]}
  ]')
  echo "$STATE_JSON" > "$CONFIG_FILE"

  run load_state
  [ "$status" -ne 0 ]
  [[ "$output" == *"accounts[0].git_email: expected a string, got null"* ]]
  [[ "$output" == *"Invalid state schema"* ]]
}

@test "load_state rejects an emit-dangerous field charset with a clear message" {
  init_state
  STATE_JSON=$(echo "$STATE_JSON" | jq --arg id 'we"ird' \
    '.accounts = [{id: $id, name: "E", ssh_alias: "gh-e", ssh_key_path: "/tmp/k", workspaces: ["/tmp/w"], git_name: "E", git_email: "e@e.com"}]')
  echo "$STATE_JSON" > "$CONFIG_FILE"

  run load_state
  [ "$status" -ne 0 ]
  [[ "$output" == *"Invalid account id"* ]]
  [[ "$output" == *"Invalid account field charset"* ]]
}

@test "load_state accepts a well-formed state file" {
  create_test_state
  save_state
  STATE_JSON=""

  run load_state
  [ "$status" -eq 0 ]

  # `run` is a subshell: load again in this shell to populate STATE_JSON
  load_state
  [ "$(get_account_count)" -eq 1 ]
}

@test "update_account routes every field through its validator" {
  create_test_state

  run update_account "personal" "name" "bad name"
  [ "$status" -ne 0 ]

  run update_account "personal" "ssh_alias" "bad alias"
  [ "$status" -ne 0 ]

  run update_account "personal" "ssh_key_path" "/tmp/key;reboot"
  [ "$status" -ne 0 ]

  run update_account "personal" "git_name" 'Evil"Name'
  [ "$status" -ne 0 ]

  run update_account "personal" "git_email" "not-an-email"
  [ "$status" -ne 0 ]

  run update_account "personal" "git_email" $'a@b.com\n[core]'
  [ "$status" -ne 0 ]

  run update_account "personal" "workspaces" '["ok", "bad\"ws"]'
  [ "$status" -ne 0 ]

  run update_account "personal" "workspaces" 'not json'
  [ "$status" -ne 0 ]

  run update_account "personal" "unknown_field" "x"
  [ "$status" -ne 0 ]

  # Nothing was written
  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].name')" = "Personal" ]
  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].git_email')" = "john@personal.com" ]

  # A valid update still goes through (direct call: `run` is a subshell)
  update_account "personal" "git_email" "new@personal.com"
  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].git_email')" = "new@personal.com" ]
}

@test "add_account rejects emit-dangerous field values" {
  init_state

  run add_account "$(account_json --arg id "evil" --arg name "Evil" --arg ssh_alias "gh-evil" --arg ssh_key_path '/tmp/key$(reboot)' --argjson workspaces '["/tmp/w"]' --arg git_name "Evil" --arg git_email "e@e.com")"
  [ "$status" -ne 0 ]

  run add_account "$(account_json --arg id "evil" --arg name "Evil" --arg ssh_alias "gh-evil" --arg ssh_key_path "/tmp/key" --argjson workspaces '["/tmp/w"]' --arg git_name 'Evil"Name' --arg git_email "e@e.com")"
  [ "$status" -ne 0 ]

  [ "$(get_account_count)" -eq 0 ]
}

@test "add_account maps fields by name, not position (issue #109)" {
  init_state

  # The misordered-args fixture (F-CLEAN-002): every value is bound out of
  # canonical order and the object's keys are deliberately scrambled, so only
  # name-based decoding can route each value to its own field.
  add_account "$(jq -nc \
    --arg git_email "john@work.com" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg id "work" \
    --arg git_name "John Work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --arg name "Work Account" \
    --arg ssh_alias "gh-work" \
    '{git_email: $git_email, workspaces: $workspaces, id: $id, git_name: $git_name, ssh_key_path: $ssh_key_path, name: $name, ssh_alias: $ssh_alias}')"

  local account
  account=$(get_account "work")
  [ "$(echo "$account" | jq -r '.id')" = "work" ]
  [ "$(echo "$account" | jq -r '.name')" = "Work Account" ]
  [ "$(echo "$account" | jq -r '.ssh_alias')" = "gh-work" ]
  [ "$(echo "$account" | jq -r '.ssh_key_path')" = "$HOME/.ssh/id_work" ]
  [ "$(echo "$account" | jq -r '.workspaces[0]')" = "$HOME/workspace/work" ]
  [ "$(echo "$account" | jq -r '.git_name')" = "John Work" ]
  [ "$(echo "$account" | jq -r '.git_email')" = "john@work.com" ]
}

@test "add_account rejects a non-object argument (issue #109)" {
  init_state

  run add_account "not-an-object"
  [ "$status" -ne 0 ]
  [[ "$output" == *"expects one account object"* ]]

  run add_account '["an", "array"]'
  [ "$status" -ne 0 ]
  [[ "$output" == *"expects one account object"* ]]

  [ "$(get_account_count)" -eq 0 ]
}

@test "add_account rejects unknown fields in the account object (issue #109)" {
  init_state

  # created_at is generated by add_account itself; a caller-supplied extra
  # field must die at the boundary instead of being silently dropped.
  run add_account "$(jq -nc \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com" \
    --arg created_at "2020-01-01T00:00:00Z" \
    '{id: $id, name: $name, ssh_alias: $ssh_alias, ssh_key_path: $ssh_key_path, workspaces: $workspaces, git_name: $git_name, git_email: $git_email, created_at: $created_at}')"
  [ "$status" -ne 0 ]
  [[ "$output" == *"only these fields"* ]]

  [ "$(get_account_count)" -eq 0 ]
}
