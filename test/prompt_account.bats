#!/usr/bin/env bats

load test_helper

# Interactive prompt helpers feed stdin via herestrings, which keeps the call
# in the current shell so the PROMPT_*/ACCOUNT_* globals stay observable.

@test "prompt_account_name sets PROMPT_NAME for a valid name" {
  init_state

  prompt_account_name <<< "myacct" >/dev/null 2>&1
  [ "$PROMPT_NAME" = "myacct" ]
}

@test "prompt_account_name retries until a valid name is given" {
  init_state

  prompt_account_name <<< $'bad name!\nmyacct' >/dev/null 2>&1
  [ "$PROMPT_NAME" = "myacct" ]
}

@test "prompt_account_workspaces collects default plus extras until empty" {
  init_state
  PROMPT_NAME="testy"
  PROMPT_WORKSPACES=()

  prompt_account_workspaces <<< $'\n~/extra\n\n' >/dev/null 2>&1
  [ "${#PROMPT_WORKSPACES[@]}" -eq 2 ]
  [ "${PROMPT_WORKSPACES[0]}" = "$HOME/workspace/testy" ]
  [ "${PROMPT_WORKSPACES[1]}" = "~/extra" ]
}

@test "prompt_account_ssh_alias defaults to gh-<name>" {
  init_state
  PROMPT_NAME="testy"

  prompt_account_ssh_alias <<< "" >/dev/null 2>&1
  [ "$PROMPT_SSH_ALIAS" = "gh-testy" ]
}

@test "prompt_account_ssh_alias retries on invalid input" {
  init_state
  PROMPT_NAME="testy"

  prompt_account_ssh_alias <<< $'bad alias!\ngh-ok' >/dev/null 2>&1
  [ "$PROMPT_SSH_ALIAS" = "gh-ok" ]
}

@test "prompt_account_ssh_key defaults inside the first workspace" {
  init_state
  PROMPT_WORKSPACES=("~/ws")

  prompt_account_ssh_key <<< "" >/dev/null 2>&1
  [ "$PROMPT_SSH_KEY_PATH" = "~/ws/.ssh/id_ed25519" ]
}

@test "prompt_account_git_identity requires name and validates email" {
  init_state

  prompt_account_git_identity <<< $'\nJane\nbad-email\njane@example.com' >/dev/null 2>&1
  [ "$PROMPT_GIT_NAME" = "Jane" ]
  [ "$PROMPT_GIT_EMAIL" = "jane@example.com" ]
}

@test "render_account_summary lists every collected field" {
  init_state
  PROMPT_NAME="testy"
  PROMPT_WORKSPACES=("~/a" "~/b")
  PROMPT_SSH_ALIAS="gh-testy"
  PROMPT_SSH_KEY_PATH="~/a/.ssh/id_ed25519"
  PROMPT_GIT_NAME="Jane"
  PROMPT_GIT_EMAIL="jane@example.com"

  run render_account_summary
  [ "$status" -eq 0 ]
  [[ "$output" == *"Account name:   testy"* ]]
  [[ "$output" == *"[0] ~/a"* ]]
  [[ "$output" == *"[1] ~/b"* ]]
  [[ "$output" == *"SSH alias:      gh-testy"* ]]
  [[ "$output" == *"Git user.email: jane@example.com"* ]]
}

@test "build_workspaces_json renders a JSON array" {
  init_state
  PROMPT_WORKSPACES=("~/a" "~/b")

  local result
  result=$(build_workspaces_json)
  [ "$result" = '["~/a","~/b"]' ]
  echo "$result" | jq -e 'length == 2 and .[1] == "~/b"' >/dev/null
}

@test "validate_account_candidate counts a duplicate account as an issue" {
  create_test_state
  PROMPT_NAME="personal"
  PROMPT_WORKSPACES=("$HOME/ws")
  PROMPT_SSH_KEY_PATH="$HOME/.ssh/missing_key"

  validate_account_candidate >/dev/null 2>&1
  [ "$PROMPT_ISSUES" -eq 1 ]
}

@test "validate_account_candidate reports zero issues for a fresh account" {
  init_state
  PROMPT_NAME="newacct"
  PROMPT_WORKSPACES=("$HOME/ws")
  PROMPT_SSH_KEY_PATH="$HOME/.ssh/missing_key"

  validate_account_candidate >/dev/null 2>&1
  [ "$PROMPT_ISSUES" -eq 0 ]
}

@test "fix_menu_workspace_remove refuses to drop the last workspace" {
  init_state
  PROMPT_WORKSPACES=("~/only")

  fix_menu_workspace_remove <<< "0" >/dev/null 2>&1
  [ "${#PROMPT_WORKSPACES[@]}" -eq 1 ]
}

@test "fix_menu_workspace_remove drops a workspace by index" {
  init_state
  PROMPT_WORKSPACES=("~/a" "~/b" "~/c")

  fix_menu_workspace_remove <<< "1" >/dev/null 2>&1
  [ "${#PROMPT_WORKSPACES[@]}" -eq 2 ]
  [ "${PROMPT_WORKSPACES[0]}" = "~/a" ]
  [ "${PROMPT_WORKSPACES[1]}" = "~/c" ]
}

@test "fix_menu_workspaces adds a workspace then finishes" {
  init_state
  PROMPT_WORKSPACES=("~/a")

  fix_menu_workspaces <<< $'a\n~/added\nd' >/dev/null 2>&1
  [ "${#PROMPT_WORKSPACES[@]}" -eq 2 ]
  [ "${PROMPT_WORKSPACES[1]}" = "~/added" ]
}

@test "fix_menu_edit_field rejects an invalid replacement" {
  init_state
  PROMPT_NAME="old"

  fix_menu_edit_field "Account name" "$PROMPT_NAME" PROMPT_NAME validate_account_name \
    "Invalid name. Use alphanumeric characters, dashes, or underscores." <<< "bad name!" >/dev/null 2>&1
  [ "$PROMPT_NAME" = "old" ]
}

@test "fix menu keeps exactly one editor definition and five routing arms (AC1)" {
  run grep -cE '^fix_menu_edit_[a-z_]+\(\) \{' "$PROJECT_ROOT/lib/state/account_fix_menu.sh"
  [ "$status" -eq 0 ]
  [ "$output" -eq 1 ]

  run grep -c 'fix_menu_edit_field "' "$PROJECT_ROOT/lib/state/account_fix_menu.sh"
  [ "$status" -eq 0 ]
  [ "$output" -eq 5 ]
}

@test "fix_account_menu choice 1 edits the account name through the helper" {
  init_state
  PROMPT_NAME="old"

  fix_account_menu <<< $'1\nnewname' >/dev/null 2>&1
  [ "$PROMPT_NAME" = "newname" ]
}

@test "fix_account_menu choice 3 edits the SSH alias through the helper" {
  init_state
  PROMPT_SSH_ALIAS="gh-old"

  fix_account_menu <<< $'3\ngh-new' >/dev/null 2>&1
  [ "$PROMPT_SSH_ALIAS" = "gh-new" ]
}

@test "fix_account_menu choice 4 edits the SSH key path through the helper" {
  init_state
  PROMPT_SSH_KEY_PATH="~/oldkey"

  fix_account_menu <<< $'4\n~/newkey' >/dev/null 2>&1
  [ "$PROMPT_SSH_KEY_PATH" = "~/newkey" ]
}

@test "fix_account_menu choice 5 edits the Git user.name through the helper" {
  init_state
  PROMPT_GIT_NAME="Old Name"

  fix_account_menu <<< $'5\nNew Name' >/dev/null 2>&1
  [ "$PROMPT_GIT_NAME" = "New Name" ]
}

@test "fix_account_menu choice 6 edits the Git user.email through the helper" {
  init_state
  PROMPT_GIT_EMAIL="old@example.com"

  fix_account_menu <<< $'6\nnew@example.com' >/dev/null 2>&1
  [ "$PROMPT_GIT_EMAIL" = "new@example.com" ]
}

@test "fix_account_menu returns 1 on abort" {
  init_state

  run fix_account_menu <<< "a"
  [ "$status" -eq 1 ]
}

@test "prompt_account_info sets ACCOUNT_* globals on clean input" {
  init_state

  prompt_account_info <<EOF >/dev/null 2>&1
e2eacct

~/extra



E2E User
e2e@example.com
EOF

  [ "$ACCOUNT_ID" = "e2eacct" ]
  [ "$ACCOUNT_NAME" = "e2eacct" ]
  [ "$ACCOUNT_SSH_ALIAS" = "gh-e2eacct" ]
  [ "$ACCOUNT_SSH_KEY_PATH" = "$HOME/workspace/e2eacct/.ssh/id_ed25519" ]
  [ "$ACCOUNT_WORKSPACES_JSON" = "[\"$HOME/workspace/e2eacct\",\"~/extra\"]" ]
  [ "$ACCOUNT_GIT_NAME" = "E2E User" ]
  [ "$ACCOUNT_GIT_EMAIL" = "e2e@example.com" ]

  # The single account object every add_account caller now passes (issue #109)
  [ "$(echo "$ACCOUNT_JSON" | jq -r '.id')" = "e2eacct" ]
  [ "$(echo "$ACCOUNT_JSON" | jq -r '.name')" = "e2eacct" ]
  [ "$(echo "$ACCOUNT_JSON" | jq -r '.ssh_alias')" = "gh-e2eacct" ]
  [ "$(echo "$ACCOUNT_JSON" | jq -r '.ssh_key_path')" = "$HOME/workspace/e2eacct/.ssh/id_ed25519" ]
  [ "$(echo "$ACCOUNT_JSON" | jq -c '.workspaces')" = "$ACCOUNT_WORKSPACES_JSON" ]
  [ "$(echo "$ACCOUNT_JSON" | jq -r '.git_name')" = "E2E User" ]
  [ "$(echo "$ACCOUNT_JSON" | jq -r '.git_email')" = "e2e@example.com" ]
}

@test "prompt_account_info fix-menu path repairs a duplicate name" {
  create_test_state

  # The defaults of 'personal' are that account's own workspace and alias, so
  # only the name may still clash (issue #275).
  prompt_account_info <<EOF >/dev/null 2>&1
personal
~/workspace/newacct

gh-newacct

Jane
jane@example.com
1
newacct
EOF

  [ "$ACCOUNT_NAME" = "newacct" ]
  [ "$ACCOUNT_ID" = "newacct" ]
}

@test "prompt_account_info returns 1 when aborted from the fix menu" {
  create_test_state

  run prompt_account_info <<EOF
personal




Jane
jane@example.com
a
EOF
  [ "$status" -eq 1 ]
}

# --- Issue #280: a rename in the fix menu moves the accepted defaults ---

@test "a rename in the fix menu moves the default workspace, alias and key path (issue #280)" {
  create_test_state

  # Renamed twice: 'Personal' still has the id of the account 'personal'.
  prompt_account_info <<EOF >/dev/null 2>&1
personal

~/extra



Jane
jane@example.com
1
Personal
1
other
EOF

  [ "$ACCOUNT_NAME" = "other" ]
  [ "$ACCOUNT_SSH_ALIAS" = "gh-other" ]
  [ "$ACCOUNT_WORKSPACES_JSON" = "[\"$HOME/workspace/other\",\"~/extra\"]" ]
  [ "$ACCOUNT_SSH_KEY_PATH" = "$HOME/workspace/other/.ssh/id_ed25519" ]
}

@test "a rename in the fix menu keeps every typed value, even one equal to its default (issue #280)" {
  create_test_state
  local ws="$HOME/workspace/personal" workspace alias key

  # <workspace>|<SSH alias>|<key path>, all typed at the prompts
  while IFS='|' read -r workspace alias key; do
    prompt_account_info <<EOF >/dev/null 2>&1 || true
personal
$workspace

$alias
$key
Jane
jane@example.com
1
other
a
EOF
    [ "$PROMPT_NAME" = "other" ]
    [ "${PROMPT_WORKSPACES[*]}" = "$workspace" ]
    [ "$PROMPT_SSH_ALIAS" = "$alias" ]
    [ "$PROMPT_SSH_KEY_PATH" = "$key" ]
  done <<EOF
$ws|gh-personal|$ws/.ssh/id_ed25519
~/clients|work-alias|~/keys/id_work
EOF
}

@test "a rename moves only the defaults when other values are typed (issue #280)" {
  create_test_state

  prompt_account_info <<EOF >/dev/null 2>&1
personal
~/clients



Jane
jane@example.com
1
other
EOF

  [ "$ACCOUNT_WORKSPACES_JSON" = '["~/clients"]' ]
  [ "$ACCOUNT_SSH_ALIAS" = "gh-other" ]
  [ "$ACCOUNT_SSH_KEY_PATH" = "~/clients/.ssh/id_ed25519" ]

  prompt_account_info <<EOF >/dev/null 2>&1
personal


work-alias
$HOME/workspace/personal/.ssh/id_ed25519
Jane
jane@example.com
1
other
EOF

  [ "$ACCOUNT_WORKSPACES_JSON" = "[\"$HOME/workspace/other\"]" ]
  [ "$ACCOUNT_SSH_ALIAS" = "work-alias" ]
  [ "$ACCOUNT_SSH_KEY_PATH" = "$HOME/workspace/personal/.ssh/id_ed25519" ]
}

@test "a rename keeps the values typed in the fix menu in place of a default (issue #280)" {
  create_test_state
  local ws="$HOME/workspace/personal"

  # The same alias, key path and workspace again, now typed: a new workspace
  # goes last, so the removal of index 0 takes the default.
  prompt_account_info <<EOF >/dev/null 2>&1 || true
personal




Jane
jane@example.com
3
gh-personal
4
$ws/.ssh/id_ed25519
2
a
$ws
r
0
d
1
other
a
EOF

  [ "$PROMPT_NAME" = "other" ]
  [ "$PROMPT_SSH_ALIAS" = "gh-personal" ]
  [ "$PROMPT_SSH_KEY_PATH" = "$ws/.ssh/id_ed25519" ]
  [ "${PROMPT_WORKSPACES[*]}" = "$ws" ]
}

@test "a rename still moves a default that the fix menu left alone (issue #280)" {
  create_test_state

  # Enter keeps the alias and the key path, and index 1 is not the default.
  prompt_account_info <<EOF >/dev/null 2>&1
personal

~/extra



Jane
jane@example.com
3

4

2
r
1
d
1
other
EOF

  [ "$ACCOUNT_SSH_ALIAS" = "gh-other" ]
  [ "$ACCOUNT_WORKSPACES_JSON" = "[\"$HOME/workspace/other\"]" ]
  [ "$ACCOUNT_SSH_KEY_PATH" = "$HOME/workspace/other/.ssh/id_ed25519" ]
}

# --- Issue #226: the input ends before the wizard is done ---

@test "prompt_line tells an empty answer and an unterminated last line from ended input (issue #226)" {
  local answer="untouched"

  prompt_line answer "Q: " < <(printf '\n')
  [ -z "$answer" ]

  prompt_line answer "Q: " < <(printf 'last "line" é')
  [ "$answer" = 'last "line" é' ]

  run prompt_line answer "Q: " < /dev/null
  [ "$status" -eq 2 ]
}

@test "prompt_account_info returns 2 wherever the input ends (issue #226)" {
  init_state
  ulimit -t 5

  # The last field needs an answer, so every shorter script ends too early.
  local answers=("acct" "~/ws" "" "gh-acct" "~/key" "Jane") count
  for ((count = 0; count <= ${#answers[@]}; count++)); do
    run prompt_account_info < <(printf '%s\n' "${answers[@]:0:count}")
    [ "$status" -eq 2 ]
    [[ "$output" != *"Account Summary"* ]]
  done
}

@test "prompt_account_info returns 2 when the input ends after a rejected answer (issue #226)" {
  init_state
  ulimit -t 5

  local answers
  for answers in 'bad name!\n' 'acct\n\n\nbad alias!\n' 'acct\n\n\n\nbad;key\n' \
    'acct\n\n\n\n\n\n' 'acct\n\n\n\n\nJane\nbad-email\n'; do
    # shellcheck disable=SC2059 # the answers are the format
    run prompt_account_info < <(printf "$answers")
    [ "$status" -eq 2 ]
  done
}

@test "prompt_account_info returns 2 when the input ends in the fix menu (issue #226)" {
  create_test_state
  ulimit -t 5

  # 'personal' already exists, so the wizard opens the fix menu.
  local choice
  for choice in '' '9\n' '1\n' '2\n' '2\na\n' '2\na\n~/two\nr\n' '3\n' '4\n' '5\n' '6\n' 't\n'; do
    # shellcheck disable=SC2059 # the answers are the format
    run prompt_account_info < <(printf "personal\n\n\n\n\nJane\njane@example.com\n$choice")
    [ "$status" -eq 2 ]
    [[ "$output" == *"[a]   Abort this account"* ]]
  done
}

@test "prompt_account_info accepts a last answer without a newline (issue #226)" {
  init_state

  prompt_account_info < <(printf 'acct\n\n\n\n\nJane\njane@example.com') >/dev/null 2>&1
  [ "$ACCOUNT_ID" = "acct" ]
  [ "$ACCOUNT_GIT_EMAIL" = "jane@example.com" ]
}

# --- Issue #267: workspace paths that Git never matches ---

@test "both workspace prompts ask again until the path is one Git can match (issue #267)" {
  init_state
  PROMPT_NAME="acct"
  local bad reason
  for bad in clients ./clients ../clients '~other/x' '/a//b' '/a/./b' '/a/.' '/a/../b' '~/x/..' '/a"b'; do
    case "$bad" in
      *'"'*) reason="Invalid workspace path" ;;
      /*|'~/'*) reason="Workspace '$bad' contains '//', '/.' or '/..'" ;;
      *) reason="Workspace '$bad' is not an absolute path" ;;
    esac

    PROMPT_WORKSPACES=()
    prompt_account_workspaces < <(printf '%s\n' "$bad" "~/first" "$bad" "/srv/.hidden/a..b/" "") \
      > /dev/null 2> "$TEST_TEMP_DIR/err"
    [ "${#PROMPT_WORKSPACES[@]}" -eq 2 ]
    [ "${PROMPT_WORKSPACES[0]}" = "~/first" ]
    [ "${PROMPT_WORKSPACES[1]}" = "/srv/.hidden/a..b/" ]
    [ "$(grep -cF "$reason" "$TEST_TEMP_DIR/err")" -eq 2 ]
  done
}

@test "the workspace prompts still end with the input after a refused path (issue #267)" {
  init_state
  ulimit -t 5
  PROMPT_NAME="acct"
  local answers
  for answers in 'clients\n' '\nclients\n'; do
    PROMPT_WORKSPACES=()
    # shellcheck disable=SC2059 # the answers are the format
    run prompt_account_workspaces < <(printf "$answers")
    [ "$status" -eq 2 ]
  done
}

@test "the fix menu refuses a workspace path that Git never matches (issue #267)" {
  init_state
  PROMPT_WORKSPACES=("~/a")
  fix_menu_workspaces < <(printf '%s\n' a clients a '~/x/../y' a '~/x//y' a '~/b' d) \
    > /dev/null 2> "$TEST_TEMP_DIR/err"
  [ "${PROMPT_WORKSPACES[*]}" = "~/a ~/b" ]
  [[ "$(< "$TEST_TEMP_DIR/err")" == *"Workspace 'clients' is not an absolute path"*"hint: start it with / or ~/"* ]]
}

# --- Issue #72: wrong key path detection ---

@test "ensure_ssh_key non-interactive fails when key missing for existing account (issue #72)" {
  create_test_state
  save_state

  local account
  account=$(get_account_by_index 0)

  # Key does not exist - the GAS_NO_PROMPT global is set (issue #110 named global), stdin is not a TTY in bats
  GAS_NO_PROMPT=true run ensure_ssh_key "$account"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not found"* || "$output" == *"non-interactive"* ]]
}

@test "ensure_ssh_key warns about suspicious path with embedded home fragment (issue #72)" {
  # Use a key path that, when ~-expanded, contains the home dir name twice.
  # $HOME in tests is $TEST_TEMP_DIR/home, so ~/home/... expands to
  # $TEST_TEMP_DIR/home/home/... which contains "$HOME" beyond the prefix.
  init_state
  add_account "$(account_json \
    --arg id "badacct" --arg name "Bad Account" --arg ssh_alias "gh-bad" \
    --arg ssh_key_path "~/home/.ssh/id_rsa" \
    --argjson workspaces "[\"$HOME/workspace/bad\"]" \
    --arg git_name "Bad User" --arg git_email "bad@example.com")"
  save_state

  local account
  account=$(get_account_by_index 0)

  GAS_NO_PROMPT=true run ensure_ssh_key "$account"
  [ "$status" -ne 0 ]
  # Either the doubled-home warning or the not-found error should fire
  [[ "$output" == *"looks wrong"* || "$output" == *"not found"* ]]
}

# --- Issue #69 criterion 4 (AC69-4): regression test for a `Host github.com`
# --- entry in ~/.ssh/config offering a different, working key ---

@test "validate_ssh_connection fails on the selected key despite a working Host github.com entry (issue #69 AC4)" {
  init_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "Wally Work" --arg git_email "wally@work.example")"
  save_state
  touch "$HOME/.ssh/id_work"

  # ~/.ssh/config offers a different (working) key for github.com
  cat > "$SSH_CONFIG" <<'SSHEOF'
Host github.com
  HostName github.com
  IdentityFile ~/.ssh/id_other
  IdentitiesOnly yes
SSHEOF

  # ssh stub: only the hardened invocation (-F /dev/null) is rejected;
  # without it the user config's other key would authenticate as another user.
  local stub_bin="$TEST_TEMP_DIR/stubbin"
  local stub_log="$TEST_TEMP_DIR/ssh-stub.log"
  mkdir -p "$stub_bin"
  touch "$stub_log"
  cat > "$stub_bin/ssh" <<STUBEOF
#!/usr/bin/env bash
echo "\$*" >> "$stub_log"
has_fnull=0
prev=""
for a in "\$@"; do
  if [[ "\$prev" == "-F" && "\$a" == "/dev/null" ]]; then has_fnull=1; fi
  prev="\$a"
done
if [[ "\$has_fnull" == "1" ]]; then
  echo "Permission denied (publickey)." >&2
  exit 255
fi
echo "Hi other-user! You've successfully authenticated, but GitHub does not provide shell access." >&2
exit 1
STUBEOF
  chmod +x "$stub_bin/ssh"

  local account
  account=$(get_account_by_index 0)
  export PATH="$stub_bin:$PATH"
  run validate_ssh_connection "$account"

  # The selected key is rejected -> the check must FAIL even though
  # ~/.ssh/config offers another working key for github.com.
  [ "$status" -ne 0 ]
  # ...and it failed via the hardened invocation that bypasses the user config
  grep -q -- "-F /dev/null" "$stub_log"
  grep -q -- "-o IdentitiesOnly=yes" "$stub_log"
  grep -q -- "-o IdentityAgent=none" "$stub_log"
  grep -q -- "-i $HOME/.ssh/id_work" "$stub_log"
}

@test "validate_ssh_connection succeeds and names the GitHub login when the selected key works (issue #69)" {
  init_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "Wally Work" --arg git_email "wally@work.example")"
  save_state
  touch "$HOME/.ssh/id_work"

  local stub_bin="$TEST_TEMP_DIR/stubbin"
  local stub_log="$TEST_TEMP_DIR/ssh-stub.log"
  mkdir -p "$stub_bin"
  touch "$stub_log"
  cat > "$stub_bin/ssh" <<STUBEOF
#!/usr/bin/env bash
echo "\$*" >> "$stub_log"
echo "Hi wally-work! You've successfully authenticated, but GitHub does not provide shell access." >&2
exit 1
STUBEOF
  chmod +x "$stub_bin/ssh"

  local account
  account=$(get_account_by_index 0)
  export PATH="$stub_bin:$PATH"
  run validate_ssh_connection "$account"
  [ "$status" -eq 0 ]
  [[ "$output" == *"wally-work"* ]]
}

@test "validate_ssh_connection tests the alias, not a file named null, without a key path (issue #245)" {
  create_test_state
  STATE_JSON="$(jq 'del(.accounts[0].ssh_key_path)' <<< "$STATE_JSON")"

  local stub_bin="$TEST_TEMP_DIR/stubbin" stub_log="$TEST_TEMP_DIR/ssh-stub.log"
  mkdir -p "$stub_bin"
  printf '#!/usr/bin/env bash\necho "$*" >> "%s"\n' "$stub_log" > "$stub_bin/ssh"
  chmod +x "$stub_bin/ssh"

  # The file that gas apply left behind before the fix.
  cd "$HOME"
  touch null
  PATH="$stub_bin:$PATH" run validate_ssh_connection "$(get_account_by_index 0)"
  [ "$status" -eq 0 ]
  [ "$(cat "$stub_log")" = "-T git@gh-personal" ]
}

@test "validate_ssh_connection shows the GitHub login without a key path (issue #245)" {
  create_test_state
  STATE_JSON="$(jq 'del(.accounts[0].ssh_key_path)' <<< "$STATE_JSON")"

  # GitHub closes the session with exit 1 after a successful login.
  local stub_bin="$TEST_TEMP_DIR/stubbin" code
  mkdir -p "$stub_bin"
  for code in 0 1; do
    printf '#!/usr/bin/env bash\necho "Hi someone! You'"'"'ve successfully authenticated"\nexit %s\n' "$code" > "$stub_bin/ssh"
    chmod +x "$stub_bin/ssh"
    PATH="$stub_bin:$PATH" run validate_ssh_connection "$(get_account_by_index 0)"
    [ "$status" -eq 0 ]
    [[ "$output" == *"(GitHub user: someone)"* ]]
  done
}
