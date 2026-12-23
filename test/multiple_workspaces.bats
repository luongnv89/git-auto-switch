#!/usr/bin/env bats

load test_helper

@test "add_account with multiple workspaces" {
  init_state

  add_account "$(account_json \
    --arg id "multi" --arg name "Multi Workspace" --arg ssh_alias "gh-multi" \
    --arg ssh_key_path "$HOME/.ssh/id_multi" \
    --argjson workspaces '["'"$HOME"'/workspace/a", "'"$HOME"'/workspace/b", "'"$HOME"'/workspace/c"]' \
    --arg git_name "Multi User" --arg git_email "multi@example.com")"

  local account
  account=$(get_account "multi")

  # Check all workspaces are stored
  local ws_count
  ws_count=$(echo "$account" | jq '.workspaces | length')
  [ "$ws_count" -eq 3 ]

  [ "$(echo "$account" | jq -r '.workspaces[0]')" = "$HOME/workspace/a" ]
  [ "$(echo "$account" | jq -r '.workspaces[1]')" = "$HOME/workspace/b" ]
  [ "$(echo "$account" | jq -r '.workspaces[2]')" = "$HOME/workspace/c" ]
}

@test "generate_git_include_block with multiple workspaces" {
  init_state
  add_account "$(account_json \
    --arg id "multi" --arg name "Multi" --arg ssh_alias "gh-multi" \
    --arg ssh_key_path "$HOME/.ssh/id_multi" \
    --argjson workspaces '["'"$HOME"'/workspace/a", "'"$HOME"'/workspace/b"]' \
    --arg git_name "Multi User" --arg git_email "multi@example.com")"

  local include_block
  include_block=$(generate_git_include_block)

  # Check both workspaces have includeIf entries
  echo "$include_block" | grep -q "gitdir:$HOME/workspace/a/"
  echo "$include_block" | grep -q "gitdir:$HOME/workspace/b/"
}

@test "validate_state catches duplicate workspaces" {
  init_state

  # Add two accounts with the same workspace
  STATE_JSON=$(echo "$STATE_JSON" | jq '.accounts = [
    {"id": "a1", "name": "Account 1", "ssh_alias": "gh-1", "workspaces": ["~/workspace"], "git_email": "a@a.com"},
    {"id": "a2", "name": "Account 2", "ssh_alias": "gh-2", "workspaces": ["~/workspace"], "git_email": "b@b.com"}
  ]')

  run validate_state
  [ "$status" -eq 1 ]
  [[ "$output" == *"Duplicate workspace:"* ]]
}

@test "validate_state catches overlapping workspaces" {
  init_state

  # One workspace is inside another
  STATE_JSON=$(echo "$STATE_JSON" | jq '.accounts = [
    {"id": "a1", "name": "Account 1", "ssh_alias": "gh-1", "workspaces": ["~/workspace"], "git_email": "a@a.com"},
    {"id": "a2", "name": "Account 2", "ssh_alias": "gh-2", "workspaces": ["~/workspace/sub"], "git_email": "b@b.com"}
  ]')

  run validate_state
  [ "$status" -eq 1 ]
  [[ "$output" == *"Overlapping workspaces:"* ]]
}

@test "validate_state reports / as overlapping any other workspace (issue #279)" {
  init_state
  local first second
  while read -r first second; do
    STATE_JSON=$(echo "$STATE_JSON" | jq --arg first "$first" --arg second "$second" '.accounts = [
      {"id": "a1", "name": "Account 1", "ssh_alias": "gh-1", "workspaces": [$first], "git_email": "a@a.com"},
      {"id": "a2", "name": "Account 2", "ssh_alias": "gh-2", "workspaces": [$second], "git_email": "b@b.com"}
    ]')

    run validate_state
    [ "$status" -eq 1 ]
    [[ "$output" == *"Overlapping workspaces: $second and $first"* ]]
  done <<'EOF'
/ /home/x
/home/x /
/ ~/workspace
~/workspace/a/b /
EOF
}

@test "sibling workspaces with a shared name prefix stay valid together (issue #279)" {
  init_state
  local ws
  for ws in "/home/x" "/home/xy" "/home/x-y"; do
    add_account "$(account_json \
      --arg id "a${ws##*/}" --arg name "Account" --arg ssh_alias "gh-${ws##*/}" \
      --arg ssh_key_path "$HOME/.ssh/id_1" --argjson workspaces "[\"$ws\"]" \
      --arg git_name "User" --arg git_email "a@example.com")"
  done
  [ "$(get_account_count)" -eq 3 ]

  run validate_state
  [ "$status" -eq 0 ]
}

@test "validate_state passes for non-overlapping workspaces" {
  init_state
  add_account "$(account_json \
    --arg id "a1" --arg name "Account 1" --arg ssh_alias "gh-1" \
    --arg ssh_key_path "$HOME/.ssh/id_1" \
    --argjson workspaces '["'"$HOME"'/workspace/a"]' \
    --arg git_name "User A" --arg git_email "a@example.com")"
  add_account "$(account_json \
    --arg id "a2" --arg name "Account 2" --arg ssh_alias "gh-2" \
    --arg ssh_key_path "$HOME/.ssh/id_2" \
    --argjson workspaces '["'"$HOME"'/workspace/b"]' \
    --arg git_name "User B" --arg git_email "b@example.com")"

  run validate_state
  [ "$status" -eq 0 ]
}

@test "workspace lookup agrees with expand_path across sampled paths" {
  init_state
  add_account "$(account_json \
    --arg id "main" --arg name "Main" --arg ssh_alias "gh-main" \
    --arg ssh_key_path "$HOME/.ssh/id_main" \
    --argjson workspaces '["~/workspace/main"]' \
    --arg git_name "Main User" --arg git_email "main@example.com")"

  # Sampled probe paths: ~ and $HOME forms, with and without trailing
  # slashes, at different depths — each sits inside the stored workspace,
  # so both canonicalization paths must resolve them to the account.
  local samples=(
    "~/workspace/main"
    "~/workspace/main/"
    "~/workspace/main/repo"
    "$HOME/workspace/main/repo"
    "$HOME/workspace/main/repo/deep/nest/"
  )
  local repo account
  for repo in "${samples[@]}"; do
    account=$(find_account_by_workspace "$repo")
    [ -n "$account" ]
    [ "$(echo "$account" | jq -r '.id')" = "main" ]
  done
}

@test "workspace lookup rejects paths outside the workspace" {
  init_state
  add_account "$(account_json \
    --arg id "main" --arg name "Main" --arg ssh_alias "gh-main" \
    --arg ssh_key_path "$HOME/.ssh/id_main" \
    --argjson workspaces '["~/workspace/main"]' \
    --arg git_name "Main User" --arg git_email "main@example.com")"

  local account
  account=$(find_account_by_workspace "$HOME/workspace/other")
  [ -z "$account" ]

  # Prefix trap: a sibling sharing the workspace name as a path prefix
  account=$(find_account_by_workspace "$HOME/workspace/main2/repo")
  [ -z "$account" ]
}

@test "workspace lookup matches through a symlinked path prefix (issue #93, macOS /var vs /private/var)" {
  init_state
  local link="$TEST_TEMP_DIR/link"
  ln -s "$HOME" "$link"
  mkdir -p "$HOME/workspace/main/repo"
  add_account "$(account_json \
    --arg id "main" --arg name "Main" --arg ssh_alias "gh-main" \
    --arg ssh_key_path "$HOME/.ssh/id_main" \
    --argjson workspaces '["'"$link"'/workspace/main"]' \
    --arg git_name "Main User" --arg git_email "main@example.com")"

  # The stored workspace goes through the symlink; the probed repo path is
  # physical. Both sides canonicalize to the same physical form, so the
  # lookup must still resolve the account.
  local account
  account=$(find_account_by_workspace "$HOME/workspace/main/repo")
  [ -n "$account" ]
  [ "$(echo "$account" | jq -r '.id')" = "main" ]
}

@test "workspace stored with a trailing slash still matches" {
  init_state
  add_account "$(account_json \
    --arg id "trail" --arg name "Trail" --arg ssh_alias "gh-trail" \
    --arg ssh_key_path "$HOME/.ssh/id_trail" \
    --argjson workspaces '["'"$HOME"'/workspace/trail/"]' \
    --arg git_name "Trail User" --arg git_email "trail@example.com")"

  local account
  account=$(find_account_by_workspace "$HOME/workspace/trail/repo")
  [ -n "$account" ]
  [ "$(echo "$account" | jq -r '.id')" = "trail" ]
}

@test "workspace with a mid-path tilde matches literally" {
  init_state
  add_account "$(account_json \
    --arg id "mid" --arg name "Mid" --arg ssh_alias "gh-mid" \
    --arg ssh_key_path "$HOME/.ssh/id_mid" \
    --argjson workspaces '["/data/~archive"]' \
    --arg git_name "Mid User" --arg git_email "mid@example.com")"

  # expand_path only expands a leading ~; the lookup must do the same,
  # not rewrite ~ in the middle of the stored path.
  local account
  account=$(find_account_by_workspace "/data/~archive/repo")
  [ -n "$account" ]
  [ "$(echo "$account" | jq -r '.id')" = "mid" ]
}

# --- Issue #101: workspaces JSON array built with jq, not concatenation -----

@test "build_workspaces_json produces valid JSON for workspaces with spaces and quotes" {
  PROMPT_WORKSPACES=("$HOME/my projects" '/tmp/w"quote' "/tmp/plain")

  local json
  json=$(build_workspaces_json)

  # jq . parses the result and it round-trips to exactly the input array
  echo "$json" | jq -e . >/dev/null
  [ "$(echo "$json" | jq -c .)" = "$(jq -nc --args '$ARGS.positional' --args "$HOME/my projects" '/tmp/w"quote' "/tmp/plain")" ]
  [ "$(echo "$json" | jq -r '.[0]')" = "$HOME/my projects" ]
  [ "$(echo "$json" | jq -r '.[1]')" = '/tmp/w"quote' ]
}

@test "build_workspaces_json emits an empty array for no workspaces" {
  PROMPT_WORKSPACES=()
  [ "$(build_workspaces_json)" = "[]" ]
}

@test "gas add stores a spaced workspace and rejects a quoted one with a clear message (no raw jq abort)" {
  init_state
  PROMPT_WORKSPACES=("$HOME/my projects")
  local ws_json
  ws_json=$(build_workspaces_json)

  # Direct call: `run` is a subshell and would not persist STATE_JSON
  add_account "$(account_json --arg id "spaced" --arg name "Spaced" --arg ssh_alias "gh-spaced" --arg ssh_key_path "$HOME/.ssh/id_spaced" --argjson workspaces "$ws_json" --arg git_name "Sam Space" --arg git_email "sam@example.com")"
  [ "$(echo "$STATE_JSON" | jq -r '.accounts[0].workspaces[0]')" = "$HOME/my projects" ]

  # A quoted workspace still builds valid JSON, then fails validation with
  # a clear message instead of a raw jq parse error under set -e
  PROMPT_WORKSPACES=('/tmp/w"quote')
  ws_json=$(build_workspaces_json)
  echo "$ws_json" | jq -e . >/dev/null
  run add_account "$(account_json --arg id "quoted" --arg name "Quoted" --arg ssh_alias "gh-quoted" --arg ssh_key_path "$HOME/.ssh/id_q" --argjson workspaces "$ws_json" --arg git_name "Quinn" --arg git_email "q@example.com")"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Invalid workspace path"* ]]
  [ "$(get_account_count)" -eq 1 ]
}
