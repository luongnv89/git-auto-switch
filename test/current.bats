#!/usr/bin/env bats

load test_helper

ESC=$'\033'

setup_current_command() {
  source "$PROJECT_ROOT/lib/commands/current.sh"
}

# make_repo <email> <origin> — a repository in the personal workspace with
# this local email and origin URL (empty = not set); becomes the directory.
make_repo() {
  local repo="$HOME/workspace/personal/project1"
  mkdir -p "$repo"
  cd "$repo"
  git init -q
  if [[ -n "$1" ]]; then git config user.email "$1"; fi
  if [[ -n "$2" ]]; then git remote add origin "$2"; fi
}

@test "current fails when git-auto-switch is not initialized" {
  setup_current_command

  run cmd_current
  [ "$status" -ne 0 ]
  [[ "$output" == *"Not initialized"* ]]
}

@test "current reports the account for a directory inside its workspace" {
  create_test_state
  save_state
  setup_current_command

  mkdir -p "$HOME/workspace/personal/project1"
  cd "$HOME/workspace/personal/project1"

  run cmd_current
  [ "$status" -eq 0 ]
  [ "$output" = "id	personal
name	Personal
status	ok
git_name	John Doe
git_email	john@personal.com
ssh_alias	gh-personal
directory	$HOME/workspace/personal/project1
workspace	$HOME/workspace/personal" ]
}

@test "current matches a repo nested below the workspace root" {
  create_test_state
  save_state
  setup_current_command

  mkdir -p "$HOME/workspace/personal/deep/nested/repo"
  cd "$HOME/workspace/personal/deep/nested/repo"

  run cmd_current
  [ "$status" -eq 0 ]
  [[ "$output" == "id	personal"* ]]
}

@test "current warns when the directory is outside every workspace" {
  create_test_state
  save_state
  setup_current_command

  git config --global user.email "global@example.com"
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"

  run cmd_current
  [ "$status" -eq 1 ]
  [[ "$output" == *"No account configured for this directory"* ]]
  [[ "$output" == *"status	warning"* ]]
  [[ "$output" == *"global_email	global@example.com"* ]]
  [[ "$output" == *"directory	$HOME/elsewhere"* ]]
}

@test "current flags a repo whose git email differs from the account" {
  create_test_state
  save_state
  setup_current_command

  local repo="$HOME/workspace/personal/project1"
  mkdir -p "$repo"
  cd "$repo"
  git init -q
  git config user.name "Wrong User"
  git config user.email "wrong@example.com"

  run cmd_current
  [ "$status" -eq 0 ]
  [[ "$output" == *"status	warning"* ]]
  [[ "$output" == *"issue	email	john@personal.com	wrong@example.com"* ]]
  [[ "$output" == *"gas audit --fix"* ]]
}

@test "current keeps full-CLI jq to one account projection per account (F-PERF-004)" {
  create_test_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
  save_state
  mkdir -p "$HOME/workspace/personal/project1"
  cd "$HOME/workspace/personal/project1"
  setup_jq_stub
  : > "$JQ_CALLS_LOG"

  run env PATH="$STUB_BIN:$PATH" JQ_CALLS_LOG="$JQ_CALLS_LOG" \
    bash "$PROJECT_ROOT/git-auto-switch" current

  [ "$status" -eq 0 ]
  [[ "$output" == "id	personal"* ]]
  [ "$(jq_projection_count)" -eq 2 ]
  # Three fixed load calls and one workspace lookup, plus two projections.
  [ "$(jq_call_count)" -eq 6 ]
}

@test "current flags an origin that bypasses the SSH alias" {
  create_test_state
  save_state
  setup_current_command

  local repo="$HOME/workspace/personal/project1"
  mkdir -p "$repo"
  cd "$repo"
  git init -q
  git config user.email "john@personal.com"
  git remote add origin "git@github.com:user/repo.git"

  run cmd_current
  [ "$status" -eq 0 ]
  [[ "$output" == *"issue	remote	gh-personal	git@github.com:user/repo.git"* ]]
}

@test "current matches the SSH alias as the exact remote host (issue #214)" {
  create_test_state
  save_state
  setup_current_command

  local repo="$HOME/workspace/personal/project1" url
  mkdir -p "$repo"
  cd "$repo"
  git init -q
  git config user.email "john@personal.com"
  git remote add origin "git@github.com:o/r.git"

  # The alias only appears in the path: still a github.com remote.
  for url in "git@github.com:o/gh-personal-tools.git" \
    "ssh://git@github.com/o/gh-personal-tools.git" \
    "https://github.com/o/gh-personal-tools.git"; do
    git remote set-url origin "$url"
    run cmd_current
    [ "$status" -eq 0 ]
    [[ "$output" == *"issue	remote	gh-personal	$url"* ]]
  done

  # The alias is the host: github.com in the path is not a mismatch.
  for url in "git@gh-personal:o/github.com-tools.git" \
    "ssh://git@gh-personal/o/github.com-tools.git"; do
    git remote set-url origin "$url"
    run cmd_current
    [ "$status" -eq 0 ]
    [[ "$output" == *"status	ok"* ]]
    [[ "$output" != *"issue"* ]]
  done
}

@test "current --help prints usage outside every workspace (issue #214)" {
  create_test_state
  save_state
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"

  run_gas current --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"gas current"* ]]
  [[ "$output" == *"--json"* ]]
  [[ "$output" != *"global_email"* ]]
}

@test "current rejects unknown flags and arguments (issue #214)" {
  run_gas current --bogus
  assert_usage_error current "Unknown option for 'current': --bogus"
  run_gas current extra
  assert_usage_error current "Unexpected extra argument for 'current': extra"
}

# --- record, --json and the shared remote check (issue #217) -----------------

@test "current reports an email that is not set (issue #217)" {
  create_test_state
  save_state
  make_repo "" ""

  run_gas current
  [ "$status" -eq 0 ]
  [[ "$output" == *$'issue\temail\tjohn@personal.com\t' ]]
  # audit --fix only removes a local email, so it cannot help here.
  [[ "$stderr" == *"hint: run 'gas apply'"* ]]

  run_gas current --json
  jq -e '.issues == [{kind: "email", expected: "john@personal.com", actual: null}]' <<< "$output"
}

@test "current hints at the command that can repair the repository (issue #217)" {
  create_test_state
  save_state

  # The wrong email is the global one: there is no local email to remove.
  git config --global user.email "global@example.com"
  make_repo "" ""
  run_gas current
  [[ "$output" == *"issue	email	john@personal.com	global@example.com" ]]
  [[ "$stderr" == *"hint: run 'gas apply'"* ]]

  git config user.email "wrong@example.com"
  run_gas current
  [[ "$stderr" == *"hint: run 'gas audit --fix'"* ]]

  # audit and apply skip an excluded repository, also seen from a subfolder.
  touch .gas-exclude
  mkdir -p sub
  cd sub
  run_gas current
  [ "$status" -eq 0 ]
  [[ "$output" == *"issue	email	john@personal.com	wrong@example.com" ]]
  [[ "$stderr" == *"hint: this repository has a .gas-exclude file"* ]]
  [[ "$stderr" != *"gas audit"* ]]
}

@test "current accepts a remote on a non-GitHub host (issue #217)" {
  create_test_state
  save_state
  make_repo "john@personal.com" "git@gitlab.com:o/r.git"

  local url
  for url in "git@gitlab.com:o/r.git" \
    "git@gitlab.com:o/github.com-tools.git" \
    "https://gitlab.com/mirrors/github.com/r.git" \
    "https://github.company.com/o/r.git" \
    "ssh://git@git.example.com:2222/github.com/r.git" \
    "/srv/mirrors/github.com/r.git"; do
    git remote set-url origin "$url"
    run_gas current
    [ "$status" -eq 0 ]
    [[ "$output" == *"status	ok"* ]]
    [[ "$output" != *"issue"* ]]
  done
}

@test "current reports every GitHub remote that bypasses the alias (issue #217)" {
  create_test_state
  add_account "$(account_json \
    --arg id "work" --arg name "Work" --arg ssh_alias "gh-work" \
    --arg ssh_key_path "$HOME/.ssh/id_work" \
    --argjson workspaces '["'"$HOME"'/workspace/work"]' \
    --arg git_name "John Work" --arg git_email "john@work.com")"
  save_state
  printf 'Host gh-old\n  HostName github.com\n' > "$HOME/.ssh/config"
  make_repo "john@personal.com" "git@github.com:o/r.git"

  # Another account's alias, an alias only ~/.ssh/config knows, and every
  # way to write the host github.com.
  local url
  for url in "git@gh-work:o/r.git" "git@gh-old:o/r.git" \
    "https://user:t@ken@github.com/o/r.git" \
    "ssh://git@ssh.github.com:443/o/r.git" \
    "git@github.com-work:o/r.git"; do
    git remote set-url origin "$url"
    run_gas current
    [ "$status" -eq 0 ]
    [[ "$output" == *"issue	remote	gh-personal	$url" ]]
  done

  # audit --fix rewrites these, so the hint names it (issue #238).
  for url in "git@gh-work:o/r.git" "git@gh-old:o/r.git" \
    "git@github.com:o/r.git" "https://github.com/o/r.git" \
    "ssh://git@github.com/o/r.git"; do
    git remote set-url origin "$url"
    run_gas current
    [[ "$stderr" == *"hint: run 'gas audit --fix' to fix these issues"* ]]
    [[ "$stderr" != *"set-url"* ]]
  done
}

@test "current hints at a repair for a remote audit --fix leaves unchanged (issue #238)" {
  create_test_state
  save_state
  make_repo "john@personal.com" "git@github.com:o/r.git"

  local url fix="git remote set-url origin git@gh-personal:o/r.git"
  for url in "https://me@github.com/o/r.git" \
    "https://user:t@ken@github.com/o/r.git" \
    "git@github.com-work:o/r.git" \
    "ssh://git@ssh.github.com:443/o/r.git" \
    "https://www.github.com/o/r.git/" \
    "github.com:/o/r.git"; do
    git remote set-url origin "$url"
    run_gas audit --fix
    [ "$(git remote get-url origin)" = "$url" ]

    run_gas current
    [ "$status" -eq 0 ]
    [[ "$output" == *"issue	remote	gh-personal	$url" ]]
    # The whole line: nothing of the user part, which can hold a token.
    [ "$stderr" = "hint: run '$fix' to fix these issues" ]

    # What the hint says repairs the remote.
    $fix
    run_gas current
    [[ "$output" == *"status	ok"* ]]
    [ -z "$stderr" ]
  done
}

@test "current hints with a placeholder when the URL names no plain owner/repo (issue #238)" {
  create_test_state
  save_state
  make_repo "john@personal.com" "git@github.com:o/r.git"

  # These cannot be copied into a command as they are.
  local url
  for url in "https://me@github.com/t0ken/o/r.git" \
    "https://me@github.com/o/r.git?t0ken" \
    "git@github.com-work:o/r';t0ken;'.git"; do
    git remote set-url origin "$url"
    run_gas current
    [ "$status" -eq 0 ]
    [ "$stderr" = "hint: run 'git remote set-url origin git@gh-personal:<owner>/<repo>.git' to fix these issues" ]
  done
}

@test "current hints at the gist path for a gist remote (issue #238)" {
  create_test_state
  save_state
  make_repo "john@personal.com" "git@github.com:o/r.git"

  # Over SSH GitHub serves a gist as <id>.git, without its owner.
  local url id="0123456789abcdef0123456789abcdef"
  local fix="git remote set-url origin git@gh-personal:$id.git"
  for url in "https://gist.github.com/o/$id.git" \
    "https://gist.github.com/$id.git" \
    "https://user:t0ken@gist.github.com/o/$id" \
    "git@gist.github.com:$id.git" \
    "ssh://git@gist.github.com/$id.git"; do
    git remote set-url origin "$url"
    run_gas audit --fix
    [ "$(git remote get-url origin)" = "$url" ]

    run_gas current
    [ "$status" -eq 0 ]
    [[ "$output" == *"issue	remote	gh-personal	$url" ]]
    [ "$stderr" = "hint: run '$fix' to fix these issues" ]

    $fix
    run_gas current
    [[ "$output" == *"status	ok"* ]]
    [ -z "$stderr" ]
  done

  # Anything but a plain id is not copied.
  for url in "https://gist.github.com/o/$id.git?t0ken" \
    "https://gist.github.com/t0ken/o/$id.git" \
    "git@gist.github.com:$id';t0ken;'.git"; do
    git remote set-url origin "$url"
    run_gas current
    [ "$status" -eq 0 ]
    [ "$stderr" = "hint: run 'git remote set-url origin git@gh-personal:<gist-id>.git' to fix these issues" ]
  done
}

@test "current hints at both repairs when the email needs another one (issue #238)" {
  create_test_state
  save_state
  local fix="run 'git remote set-url origin git@gh-personal:o/r.git'"

  # A local email, which audit --fix removes.
  make_repo "wrong@example.com" "git@github.com-work:o/r.git"
  run_gas current
  [ "$stderr" = "hint: $fix, then 'gas audit --fix', to fix these issues" ]

  # No local email: only apply writes the account's identity.
  git config --unset user.email
  run_gas current
  [ "$stderr" = "hint: $fix, then 'gas apply', to fix these issues" ]

  touch .gas-exclude
  run_gas current
  [[ "$stderr" == *"hint: this repository has a .gas-exclude file"* ]]
  [[ "$stderr" != *"set-url"* ]]
}

@test "current --json reports the account and its issues (issue #217)" {
  create_test_state
  save_state
  git config --global user.name "Global \"日\""
  make_repo "wrong@example.com" "https://github.com/o/r.git"

  FORCE_COLOR=1 run_gas current --json
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [[ "$output" != *"$ESC"* ]]
  jq -e --arg home "$HOME" '. == {
    directory: "\($home)/workspace/personal/project1",
    account: {id: "personal", name: "Personal", git_name: "John Doe",
      git_email: "john@personal.com", ssh_alias: "gh-personal",
      ssh_key_path: "\($home)/.ssh/id_personal",
      workspaces: ["\($home)/workspace/personal"],
      workspace: "\($home)/workspace/personal"},
    global: {name: "Global \"日\"", email: null},
    issues: [
      {kind: "email", expected: "john@personal.com", actual: "wrong@example.com"},
      {kind: "remote", expected: "gh-personal", actual: "https://github.com/o/r.git"}]
  }' <<< "$output"
}

@test "current --json outside every workspace has a null account and exits 1 (issue #217)" {
  create_test_state
  save_state
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"

  run_gas current --json
  [ "$status" -eq 1 ]
  [ -z "$stderr" ]
  jq -e --arg dir "$HOME/elsewhere" '. == {directory: $dir, account: null,
    global: {name: null, email: null}, issues: []}' <<< "$output"
}

@test "current says that no accounts are configured (issue #249)" {
  init_state
  save_state
  git config --global user.email "global@example.com"
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"

  run_gas current
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"No accounts configured: the global Git identity applies"* ]]
  [[ "$stderr" == *"hint: run 'gas add'"* ]]
  [ "$output" = $'status\twarning\nglobal_name\t\nglobal_email\tglobal@example.com\n'"directory	$HOME/elsewhere" ]
}

@test "current --json without accounts has a null account and exits 1 (issue #249)" {
  init_state
  save_state
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"

  run_gas current --json
  [ "$status" -eq 1 ]
  [ -z "$stderr" ]
  # -s: exactly one document.
  jq -es --arg dir "$HOME/elsewhere" '. == [{directory: $dir, account: null,
    global: {name: null, email: null}, issues: []}]' <<< "$output"
}

@test "current matches no account whose workspaces are empty (issue #249)" {
  create_test_state
  STATE_JSON="$(jq '.accounts[0].workspaces = []' <<< "$STATE_JSON")"
  save_state
  mkdir -p "$HOME/elsewhere"
  cd "$HOME/elsewhere"

  run_gas current
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"No account configured for this directory"* ]]
  [[ "$stderr" != *"No accounts configured"* ]]

  run_gas current --json
  [ "$status" -eq 1 ]
  [ -z "$stderr" ]
  jq -es --arg dir "$HOME/elsewhere" '. == [{directory: $dir, account: null,
    global: {name: null, email: null}, issues: []}]' <<< "$output"
}

@test "current draws a record that fits 40 cells (issue #217)" {
  create_test_state
  save_state
  make_repo "wrong@example.com" "https://github.com/o/r.git"

  LC_ALL=C.UTF-8 COLUMNS=40 FORCE_COLOR=1 run_gas current
  [ "$status" -eq 0 ]
  [[ "$output" == *"$ESC["* ]]
  local plain line word
  plain="$(sed "s/$ESC\[[0-9;]*m//g" <<< "$output")"
  [[ "${plain%%$'\n'*}" == "╭─┐current account┌─"*"╮" ]]
  grep -Eq '^│ status +▲ warning +│$' <<< "$plain"
  for word in id name git ssh dir workspace email remote; do
    grep -Eq "^│ $word +[^ ]" <<< "$plain"
  done
  # Counted by jq, in code points: bash and awk may count bytes here.
  [ "$(jq -Rn '[inputs | length] | max' <<< "$plain")" -eq 40 ]

  # Outside every workspace: the same box with the global identity.
  cd "$HOME"
  LC_ALL=C.UTF-8 COLUMNS=40 FORCE_COLOR=1 run_gas current
  [ "$status" -eq 1 ]
  [[ "$output" == *"global email"* ]]
  [[ "$output" == *"<not set>"* ]]
  plain="$(sed "s/$ESC\[[0-9;]*m//g" <<< "$output")"
  [ "$(jq -Rn '[inputs | length] | max' <<< "$plain")" -eq 40 ]
}
