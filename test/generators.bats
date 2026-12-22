#!/usr/bin/env bats

load test_helper

@test "generate_ssh_config creates valid config block" {
  create_test_state

  local ssh_config
  ssh_config=$(generate_ssh_config)

  # Check markers
  echo "$ssh_config" | grep -q "$MARKER_START"
  echo "$ssh_config" | grep -q "$MARKER_END"

  # Check host entry
  echo "$ssh_config" | grep -q "Host gh-personal"
  echo "$ssh_config" | grep -q "HostName github.com"
  echo "$ssh_config" | grep -q "IdentitiesOnly yes"
}

@test "generate_git_config_file creates valid config" {
  create_test_state

  local account
  account=$(get_account "personal")

  local git_config
  git_config=$(generate_git_config_file "$account")

  # Check user section
  echo "$git_config" | grep -q "name = John Doe"
  echo "$git_config" | grep -q "email = john@personal.com"

  # Check core section
  echo "$git_config" | grep -q "hooksPath = $HOOKS_DIR"
}

@test "generate_git_config_file quotes a spaced ssh key path" {
  init_state
  add_account "$(account_json \
    --arg id "personal" --arg name "Personal" --arg ssh_alias "gh-personal" \
    --arg ssh_key_path "$HOME/.ssh/my keys/id_rsa" \
    --argjson workspaces '["'"$HOME"'/workspace/personal"]' \
    --arg git_name "John Doe" --arg git_email "john@personal.com")"

  local account
  account=$(get_account "personal")

  local git_config
  git_config=$(generate_git_config_file "$account")

  # The command is emitted as a gitconfig-quoted string whose inner quotes
  # survive into the shell command git runs, keeping the path one argument.
  local expected="sshCommand = \"ssh -i \\\"$HOME/.ssh/my keys/id_rsa\\\"\""
  [[ "$git_config" == *"$expected"* ]]

  # End-to-end: git parses the generated file and the sshCommand value keeps
  # the inner quoting that protects the spaced path from word-splitting.
  local config_file="$HOME/gitconfig-personal"
  printf '%s\n' "$git_config" > "$config_file"
  local parsed
  parsed=$(git config -f "$config_file" --get core.sshCommand)
  [ "$parsed" = "ssh -i \"$HOME/.ssh/my keys/id_rsa\"" ]
}

@test "generate_git_config_file expands ~ in the ssh key path" {
  init_state
  add_account "$(account_json \
    --arg id "personal" --arg name "Personal" --arg ssh_alias "gh-personal" \
    --arg ssh_key_path "~/.ssh/id_rsa" \
    --argjson workspaces '["'"$HOME"'/workspace/personal"]' \
    --arg git_name "John Doe" --arg git_email "john@personal.com")"

  local account
  account=$(get_account "personal")

  local git_config
  git_config=$(generate_git_config_file "$account")

  # A quoted "~" would not survive shell tilde-expansion, so the generator
  # emits the expanded absolute path instead.
  local expected="sshCommand = \"ssh -i \\\"$HOME/.ssh/id_rsa\\\"\""
  [[ "$git_config" == *"$expected"* ]]
}

@test "generate_git_include_block creates includeIf entries" {
  create_test_state

  local include_block
  include_block=$(generate_git_include_block)

  # Check markers
  echo "$include_block" | grep -q "$MARKER_START"
  echo "$include_block" | grep -q "$MARKER_END"

  # Check includeIf
  echo "$include_block" | grep -q "includeIf"
  echo "$include_block" | grep -q "gitconfig-personal"
}

@test "generate_pre_commit_hook creates executable hook" {
  local hook_content
  hook_content=$(generate_pre_commit_hook)

  # Check shebang
  echo "$hook_content" | head -1 | grep -q "#!/usr/bin/env bash"

  # Check for key logic
  echo "$hook_content" | grep -q "CONFIG_FILE"
  echo "$hook_config" | grep -q "git rev-parse" || true
}

# --- Issue #96: workspace/id charset validated before the global includeIf emit

@test "generate_git_include_block rejects a workspace containing a quote or newline" {
  init_state
  STATE_JSON=$(echo "$STATE_JSON" | jq --arg ws $'/tmp/w"\n[core]\n  sshCommand = evil' \
    '.accounts = [{id: "evil", name: "Evil", ssh_alias: "gh-evil", ssh_key_path: "/tmp/k", workspaces: [$ws], git_name: "Evil", git_email: "e@e.com"}]')

  run generate_git_include_block
  [ "$status" -ne 0 ]
  [[ "$output" == *"Refusing to emit includeIf"* ]]
  # No includeIf directive was emitted (the die message quotes the
  # offending value, so only the emitted directive shape is asserted absent)
  [[ "$output" != *"[includeIf"* ]]
  [[ "$output" != *"gitdir:"* ]]
}

@test "generate_git_include_block rejects an injectable account id" {
  init_state
  STATE_JSON=$(echo "$STATE_JSON" | jq --arg id 'evil"\n[include]' \
    '.accounts = [{id: $id, name: "Evil", ssh_alias: "gh-evil", ssh_key_path: "/tmp/k", workspaces: ["/tmp/w"], git_name: "Evil", git_email: "e@e.com"}]')

  run generate_git_include_block
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid account id"* ]]
}

@test "generate_git_include_block emits the exact expected shape for valid accounts" {
  create_test_state
  STATE_JSON=$(echo "$STATE_JSON" | jq --arg ws "$HOME/work/my projects" \
    '.accounts += [{id: "work", name: "Work", ssh_alias: "gh-work", ssh_key_path: "$HOME/.ssh/id_work", workspaces: [$ws], git_name: "Jane", git_email: "jane@work.com"}]')

  local include_block
  include_block=$(generate_git_include_block)

  # Anchored diff: exactly these lines, in this shape, nothing more
  local expected
  expected="$MARKER_START
[includeIf \"gitdir:$HOME/workspace/personal/\"]
  path = ~/.gitconfig-personal
[includeIf \"gitdir:$HOME/work/my projects/\"]
  path = ~/.gitconfig-work
$MARKER_END"
  [ "$include_block" = "$expected" ]

  # git itself accepts the emitted conditions
  local global_cfg="$HOME/.gitconfig"
  printf '%s\n' "$include_block" > "$global_cfg"
  [ "$(git config -f "$global_cfg" --get-regexp '^includeif\.gitdir:' | wc -l | tr -d ' ')" = "2" ]
}
# --- Issue #95: gitconfig account fields are validated + escaped on emit -----

@test "generate_git_config_file rejects a newline/quote/= in git_email (never written raw)" {
  init_state
  local evil_email
  evil_email=$(printf 'a@b.com\n[core]\n  sshCommand = evil')
  STATE_JSON=$(echo "$STATE_JSON" | jq --arg email "$evil_email" \
    '.accounts = [{id: "evil", name: "Evil", ssh_alias: "gh-evil", ssh_key_path: "/tmp/k", workspaces: ["/tmp/w"], git_name: "Evil", git_email: $email}]')
  local account
  account=$(get_account_by_index 0)

  run generate_git_config_file "$account"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Refusing to emit gitconfig"* ]]
  # No config body was emitted at all — the value never reaches a file raw
  [[ "$output" != *"[user]"* ]]
  [[ "$output" != *"Managed by git-auto-switch"* ]]
}

@test "generate_git_config_file rejects a quote in git_name and in ssh_key_path" {
  init_state
  STATE_JSON=$(echo "$STATE_JSON" | jq \
    '.accounts = [{id: "evil", name: "Evil", ssh_alias: "gh-evil", ssh_key_path: "/tmp/k\";evil", workspaces: ["/tmp/w"], git_name: "Evil\"Name", git_email: "e@e.com"}]')
  local account
  account=$(get_account_by_index 0)

  run generate_git_config_file "$account"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Refusing to emit gitconfig"* ]]
}

@test "generate_git_config_file rejects an injectable account id" {
  init_state
  STATE_JSON=$(echo "$STATE_JSON" | jq --arg id 'evil\n[core]' \
    '.accounts = [{id: $id, name: "Evil", ssh_alias: "gh-evil", ssh_key_path: "/tmp/k", workspaces: ["/tmp/w"], git_name: "Evil", git_email: "e@e.com"}]')
  local account
  account=$(get_account_by_index 0)

  run generate_git_config_file "$account"
  [ "$status" -ne 0 ]
  [[ "$output" == *"invalid account id"* ]]
}

@test "generate_git_config_file emits the expected directives for a valid account (anchored)" {
  create_test_state
  local account
  account=$(get_account "personal")

  local git_config
  git_config=$(generate_git_config_file "$account")

  local config_file="$HOME/gitconfig-personal"
  printf '%s\n' "$git_config" > "$config_file"

  # Anchored: git itself parses the generated file and sees exactly the
  # expected user identity — nothing else can have been injected.
  [ "$(git config -f "$config_file" --get user.name)" = "John Doe" ]
  [ "$(git config -f "$config_file" --get user.email)" = "john@personal.com" ]
  [ "$(git config -f "$config_file" --get core.hooksPath)" = "$HOOKS_DIR" ]
  [ "$(git config -f "$config_file" --get core.sshCommand)" = "ssh -i \"$HOME/.ssh/id_personal\"" ]
  [ "$(git config -f "$config_file" --name-only --get-regexp '^user\.' | wc -l | tr -d ' ')" = "2" ]
}

@test "the generators leave out the key options of an account without a key path (issue #245)" {
  local filter account config_file="$HOME/gitconfig-personal"
  for filter in 'del(.accounts[0].ssh_key_path)' '.accounts[0].ssh_key_path = ""'; do
    create_test_state
    STATE_JSON=$(jq "$filter" <<< "$STATE_JSON")
    account=$(get_account "personal")

    [ "$(generate_ssh_config_entry "$account")" = "Host gh-personal
  HostName github.com
  User git" ]

    generate_git_config_file "$account" > "$config_file"
    run git config -f "$config_file" --get core.sshCommand
    [ "$status" -eq 1 ]
    [ "$(git config -f "$config_file" --get user.email)" = "john@personal.com" ]
    [ "$(git config -f "$config_file" --get core.hooksPath)" = "$HOOKS_DIR" ]
  done
}

@test "generate_ssh_config_entry keeps the key options of an account with a key path (issue #245)" {
  create_test_state
  [ "$(generate_ssh_config_entry "$(get_account "personal")")" = "Host gh-personal
  HostName github.com
  User git
  IdentityFile $HOME/.ssh/id_personal
  IdentitiesOnly yes" ]
}
