#!/usr/bin/env bash
# Audit repositories for identity issues

# Shared command helpers (parse_flags / run_steps / print_summary, issue #112).
# Resolved from this file's own location (two levels up = repo root) so the
# helpers load both from the gas entry point and when a bats test sources
# this file directly.
_GAS_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source "$_GAS_REPO_ROOT/lib/commands/common.sh"

# The scan collects its result in these globals, reset per invocation, and one
# renderer prints them at the end (issue #218). One entry per repository:
#   GAS_AUDIT_ACCOUNT, GAS_AUDIT_PATH, GAS_AUDIT_STATUS (ok, warning, fixed,
#   excluded or error), GAS_AUDIT_NOTE (why it was not checked) and
#   GAS_AUDIT_END (the number of issues found up to and including it).
# One entry per issue, in repository order:
#   GAS_AUDIT_KIND (email or remote), GAS_AUDIT_EXPECTED, GAS_AUDIT_ACTUAL,
#   GAS_AUDIT_UNKNOWN (the unconfigured alias a remote uses, if any) and
#   GAS_AUDIT_REPAIRED (true or false).
cmd_audit() {
  parse_flags audit "$@"
  if [[ "$GAS_HELP_SHOWN" == true ]]; then
    return 0
  fi

  # Check if initialized
  if ! load_state; then
    die "Not initialized. Run 'git-auto-switch init' first."
  fi

  # stdout carries only the report; progress goes to stderr.
  local GAS_LOG_FD=2
  local account_count i j
  account_count=$(get_account_count)

  GAS_AUDIT_FAILED=0 GAS_AUDIT_FIXED=0
  GAS_AUDIT_ACCOUNT=() GAS_AUDIT_PATH=() GAS_AUDIT_STATUS=() GAS_AUDIT_NOTE=()
  GAS_AUDIT_END=() GAS_AUDIT_KIND=() GAS_AUDIT_EXPECTED=() GAS_AUDIT_ACTUAL=()
  GAS_AUDIT_UNKNOWN=() GAS_AUDIT_REPAIRED=()

  if [[ $account_count -eq 0 ]]; then
    log_warn "No accounts configured"
    log_hint "run 'gas add' to add an account"
    if [[ "$GAS_JSON" == true ]]; then
      _audit_json
    fi
    return 0
  fi

  _audit_collect_aliases "$account_count"

  for ((i=0; i<account_count; i++)); do
    # Single jq projection: all fields + workspaces in one call (F-PERF-003)
    read_account_fields "$i"
    log_info "Auditing account: $ACCT_NAME"
    for ((j=0; j<${#ACCT_WORKSPACES[@]}; j++)); do
      _audit_workspace "${ACCT_WORKSPACES[$j]}"
    done
  done

  if [[ "$GAS_JSON" == true ]]; then
    _audit_json
  elif style_is_boxed; then
    _audit_boxed
  else
    _audit_plain
  fi
  _audit_close
}

# _audit_collect_aliases <account_count> — build the list of all configured
# SSH aliases for unknown-alias detection (issue #71) into
# GAS_AUDIT_ALL_ALIASES (issue #112), from the cached account projections —
# no per-account jq fork (issue #121); load_state has already warmed the
# projection cache.
_audit_collect_aliases() {
  local account_count="$1" a
  GAS_AUDIT_ALL_ALIASES=""
  for ((a=0; a<account_count; a++)); do
    read_account_fields "$a"
    GAS_AUDIT_ALL_ALIASES+="$ACCT_SSH_ALIAS"$'\n'
  done
}

# _audit_workspace <workspace> — audit every repository inside one workspace
# of the account in ACCT_*.
_audit_workspace() {
  local workspace="$1"

  local expanded_workspace
  expanded_workspace=$(expand_path "$workspace")

  log_info "  Workspace: $workspace"

  if [[ ! -d "$expanded_workspace" ]]; then
    log_warn "  Workspace directory does not exist"
    return 0
  fi

  # Find repositories
  local repos
  repos=$(find_git_repos "$workspace")

  if [[ -z "$repos" ]]; then
    log_info "  No repositories found"
    return 0
  fi

  # Issue #116: in fix mode, pre-compute this workspace's access-probe
  # verdicts in bounded parallel batches so the per-repo fixes below
  # never block on serial ls-remote round trips.
  if [[ "$GAS_AUDIT_FIX" == true ]]; then
    gas_prime_probe_verdicts "$repos" "$ACCT_SSH_ALIAS"
  fi

  local repo
  while IFS= read -r repo; do
    _audit_repo "$repo"
  done <<< "$repos"
}

# _audit_repo <repo> — check one repository, fix it in fix mode, and record
# the result.
_audit_repo() {
  local repo="$1" first=${#GAS_AUDIT_KIND[@]} state=ok

  # Issue #74: respect .gas-exclude — skip excluded repos entirely
  if repo_is_excluded "$repo"; then
    log_info "Skipped excluded repository: $repo (.gas-exclude present)"
    _audit_add_repo "$repo" excluded ".gas-exclude present"
    return 0
  fi

  # $PWD instead of $(pwd) (issue #121): same logical cwd, no fork.
  local current_dir="$PWD"

  if ! cd "$repo"; then
    log_warn "Cannot access repository: $repo (skipping)"
    _audit_add_repo "$repo" error "cannot access the repository"
    return 0
  fi

  _audit_check_repo
  if [[ ${#GAS_AUDIT_KIND[@]} -gt $first ]]; then
    log_warn "Issues in: $repo"
    state=fixed
    _audit_handle_issues "$repo" "$first" || state=warning
  fi

  if ! cd "$current_dir"; then
    log_warn "Failed to return to directory: $current_dir after auditing $repo"
    _audit_add_repo "$repo" error "cannot return to $current_dir"
    return 0
  fi
  _audit_add_repo "$repo" "$state" ""
}

# _audit_add_repo <repo> <status> <note> — records one repository, after its
# issues.
_audit_add_repo() {
  local n=${#GAS_AUDIT_PATH[@]}
  GAS_AUDIT_ACCOUNT[n]="$ACCT_ID"
  GAS_AUDIT_PATH[n]="$1"
  GAS_AUDIT_STATUS[n]="$2"
  GAS_AUDIT_NOTE[n]="$3"
  GAS_AUDIT_END[n]=${#GAS_AUDIT_KIND[@]}
  if [[ "$2" == error ]]; then
    GAS_AUDIT_FAILED=$((GAS_AUDIT_FAILED + 1))
  fi
}

# _audit_add_issue <kind> <expected> <actual> <unknown alias>
_audit_add_issue() {
  local n=${#GAS_AUDIT_KIND[@]}
  GAS_AUDIT_KIND[n]="$1"
  GAS_AUDIT_EXPECTED[n]="$2"
  GAS_AUDIT_ACTUAL[n]="$3"
  GAS_AUDIT_UNKNOWN[n]="$4"
  GAS_AUDIT_REPAIRED[n]=false
}

# _audit_check_repo — records the issues of the repository in the current
# directory. Two git reads, whatever it finds (issue #121).
_audit_check_repo() {
  local email origin_url unknown=""
  email=$(git config user.email 2>/dev/null || true)
  origin_url=$(git remote get-url origin 2>/dev/null || true)

  if [[ "$email" != "$ACCT_GIT_EMAIL" ]]; then
    _audit_add_issue email "$ACCT_GIT_EMAIL" "$email" ""
  fi
  if ! remote_fits_account "$origin_url" "$ACCT_SSH_ALIAS"; then
    # Issue #71: name an alias that no account is configured for.
    if [[ -n "$GAS_REMOTE_OTHER_ALIAS" ]] &&
      ! gas_alias_list_contains "$GAS_AUDIT_ALL_ALIASES" "$GAS_REMOTE_OTHER_ALIAS"; then
      unknown="$GAS_REMOTE_OTHER_ALIAS"
    fi
    _audit_add_issue remote "$ACCT_SSH_ALIAS" "$origin_url" "$unknown"
  fi
}

# _audit_handle_issues <repo> <first> — reports the issues from index <first>
# on and, in fix mode, repairs them. Fails when one of them remains.
_audit_handle_issues() {
  local repo="$1" n remaining=0
  for ((n=$2; n<${#GAS_AUDIT_KIND[@]}; n++)); do
    _audit_issue_text "$n"
    log_warn "  $GAS_AUDIT_TEXT"
    if [[ "$GAS_AUDIT_FIX" == true ]] && _audit_fix "${GAS_AUDIT_KIND[$n]}" "$repo"; then
      GAS_AUDIT_REPAIRED[n]=true
      GAS_AUDIT_FIXED=$((GAS_AUDIT_FIXED + 1))
    else
      remaining=1
    fi
  done
  return "$remaining"
}

# _audit_issue_text <n> — GAS_AUDIT_TEXT = issue n with both values,
# GAS_AUDIT_LABEL = only its kind. Both say when it is fixed.
_audit_issue_text() {
  local n="$1"
  GAS_AUDIT_LABEL="${GAS_AUDIT_KIND[$n]}"
  GAS_AUDIT_TEXT="$GAS_AUDIT_LABEL: expected ${GAS_AUDIT_EXPECTED[$n]}, actual ${GAS_AUDIT_ACTUAL[$n]:-<not set>}"
  if [[ -n "${GAS_AUDIT_UNKNOWN[$n]}" ]]; then
    GAS_AUDIT_TEXT+=" [unknown alias: ${GAS_AUDIT_UNKNOWN[$n]}]"
  fi
  if [[ "${GAS_AUDIT_REPAIRED[$n]}" == true ]]; then
    GAS_AUDIT_LABEL+=" fixed"
    GAS_AUDIT_TEXT+=" (fixed)"
  fi
}

# _audit_fix <kind> <repo> — repairs one issue of the repository in the
# current directory. Succeeds only when the check that found it now passes, so
# the count of fixed issues never includes one the next audit reports again.
_audit_fix() {
  if [[ "$1" == email ]]; then
    _audit_fix_email
  else
    _audit_fix_remote "$2"
  fi
}

# Removes the local user.email, so that the account's includeIf applies. The SSH
# command of 'gas apply <id>' goes too, unless the remote still needs its key.
_audit_fix_email() {
  local email result="the email is still"
  if git config --local --unset-all user.email; then
    result="removed local user.email, but the email is now"
    drop_repo_ssh_command "$PWD" "$ACCT_SSH_ALIAS"
  fi
  email=$(git config user.email 2>/dev/null || true)
  if [[ "$email" == "$ACCT_GIT_EMAIL" ]]; then
    log_success "  Fixed: Removed local user.email (will use global includeIf)"
    return 0
  fi
  log_warn "  Not fixed: $result ${email:-<not set>}; run 'gas apply' to write the account's identity"
  return 1
}

# Rewrites the remote to the SSH alias. Non-GitHub hosts and repositories the
# account cannot access are left unchanged (issues #71, #74).
_audit_fix_remote() {
  local repo="$1" origin_url
  rewrite_repo_remotes "$repo" "$ACCT_SSH_ALIAS"
  origin_url=$(git remote get-url origin 2>/dev/null || true)
  if remote_fits_account "$origin_url" "$ACCT_SSH_ALIAS"; then
    log_success "  Fixed: Rewrote remote to use $ACCT_SSH_ALIAS"
    drop_repo_ssh_command "$repo" "$ACCT_SSH_ALIAS"
    return 0
  fi
  log_warn "  Not fixed: the remote is still $origin_url"
  return 1
}

# _audit_counts — GAS_AUDIT_COUNTS = the summary parts, the same for every
# layout. The fixed count is only there in fix mode.
_audit_counts() {
  GAS_AUDIT_COUNTS=(
    "$(count_label "${#GAS_AUDIT_PATH[@]}" repo)"
    "$(count_label "${#GAS_AUDIT_KIND[@]}" issue)"
    "$GAS_AUDIT_FAILED failed"
  )
  if [[ "$GAS_AUDIT_FIX" == true ]]; then
    GAS_AUDIT_COUNTS[3]="$GAS_AUDIT_FIXED fixed"
  fi
}

# _audit_boxed — the repository table for a terminal. The detail column only
# names the issues: their values are in the progress lines above the table.
_audit_boxed() {
  local r n=0 path detail
  render_table_begin
  render_table_column "repo" 1
  render_table_column "status" 1 status
  render_table_column "account" 2
  render_table_column "detail" 3
  for ((r=0; r<${#GAS_AUDIT_PATH[@]}; r++)); do
    path="${GAS_AUDIT_PATH[$r]}" detail="${GAS_AUDIT_NOTE[$r]}"
    if [[ "$path" == "$HOME/"* ]]; then
      path='~'"${path#"$HOME"}"
    fi
    for ((; n<GAS_AUDIT_END[r]; n++)); do
      _audit_issue_text "$n"
      detail+="${detail:+, }$GAS_AUDIT_LABEL"
    done
    render_table_row "$path" "${GAS_AUDIT_STATUS[$r]}" "${GAS_AUDIT_ACCOUNT[$r]}" "$detail"
  done
  _audit_counts
  render_box_top "repository audit"
  if [[ ${#GAS_AUDIT_PATH[@]} -eq 0 ]]; then
    render_box_line "No repositories found"
  fi
  render_table
  render_box_bottom "${GAS_AUDIT_COUNTS[@]}"
}

# _audit_plain — one tab-separated record per repository for a pipe, and the
# counts on stderr. The field order is a contract for scripts (issue #218).
_audit_plain() {
  local r n=0 detail counts
  for ((r=0; r<${#GAS_AUDIT_PATH[@]}; r++)); do
    detail="${GAS_AUDIT_NOTE[$r]}"
    for ((; n<GAS_AUDIT_END[r]; n++)); do
      _audit_issue_text "$n"
      detail+="${detail:+; }$GAS_AUDIT_TEXT"
    done
    render_plain_row "${GAS_AUDIT_ACCOUNT[$r]}" "${GAS_AUDIT_PATH[$r]}" \
      "${GAS_AUDIT_STATUS[$r]}" "$detail"
  done
  _audit_counts
  printf -v counts '%s, ' "${GAS_AUDIT_COUNTS[@]}"
  log_info "Summary: ${counts%, }"
}

# _audit_json — prints {repos[{account,path,status,issues[{kind,expected,
# actual,fixed}]}],summary{total,issues,failed,fixed}}. A Git value that is not
# set is null. One jq call builds it, however many repositories there are.
_audit_json() {
  local r n=0
  # shellcheck disable=SC2016  # $f, $failed and $fixed are jq variables
  local filter='
    reduce (split("\u001e")[] | select(. != "") | split("\u001f")) as $f ([];
      if $f[0] == "repo" then
        . + [{account: $f[1], path: $f[2], status: $f[3], issues: []}]
      else
        .[-1].issues += [{kind: $f[1], expected: $f[2],
          actual: (if $f[3] == "" then null else $f[3] end), fixed: ($f[4] == "true")}]
      end)
    | {repos: ., summary: {total: length, issues: (map(.issues | length) | add // 0),
        failed: $failed, fixed: $fixed}}
  '
  for ((r=0; r<${#GAS_AUDIT_PATH[@]}; r++)); do
    _audit_json_record repo "${GAS_AUDIT_ACCOUNT[$r]}" "${GAS_AUDIT_PATH[$r]}" \
      "${GAS_AUDIT_STATUS[$r]}"
    for ((; n<GAS_AUDIT_END[r]; n++)); do
      _audit_json_record issue "${GAS_AUDIT_KIND[$n]}" "${GAS_AUDIT_EXPECTED[$n]}" "${GAS_AUDIT_ACTUAL[$n]}" "${GAS_AUDIT_REPAIRED[$n]}"
    done
  done | jq -RsM --argjson failed "$GAS_AUDIT_FAILED" \
    --argjson fixed "$GAS_AUDIT_FIXED" "$filter"
}

# _audit_json_record <field>... — one record for the jq filter above. The two
# separators are dropped from the fields, so no value can forge a record.
_audit_json_record() {
  local field sep=""
  for field in "$@"; do
    # Unquoted: Bash 3.2 does not expand $'...' inside double quotes.
    field=${field//[$'\x1e\x1f']/}
    printf '%s%s' "$sep" "$field"
    sep=$'\x1f'
  done
  printf '\x1e'
}

# _audit_close — says what to do next on stderr, and returns the exit status
# of the audit: 1 when it found issues, also when it fixed them.
_audit_close() {
  local issues=${#GAS_AUDIT_KIND[@]}
  if [[ $GAS_AUDIT_FAILED -gt 0 ]]; then
    log_warn "Failed to audit $(count_label "$GAS_AUDIT_FAILED" repo)"
  fi
  if [[ $issues -eq 0 ]]; then
    if [[ $GAS_AUDIT_FAILED -gt 0 ]]; then
      return 1
    fi
    log_success "All repositories are correctly configured!"
    return 0
  fi
  if [[ "$GAS_AUDIT_FIX" != true ]]; then
    log_hint "run 'gas audit --fix' to fix these issues"
  elif [[ $GAS_AUDIT_FIXED -eq $issues ]]; then
    log_success "Fixed $(count_label "$issues" issue)"
  else
    log_warn "Fixed $GAS_AUDIT_FIXED of $(count_label "$issues" issue), $((issues - GAS_AUDIT_FIXED)) not fixed"
  fi
  return 1
}
