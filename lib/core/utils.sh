#!/usr/bin/env bash
# Common utilities

# Canonicalize a path: expand a leading ~ to $HOME and strip trailing slashes.
# This is the single canonicalizer every workspace/path comparison routes
# through (state lookup, apply/audit/validate, gas current). The generated
# pre-commit hook cannot call it, so it embeds a mirror — keep the two in
# sync (see lib/generators/hooks.sh).
expand_path() {
  local path="$1"
  path="${path/#\~/$HOME}"
  # Drop trailing slashes so "~/ws" and "~/ws/" compare equal; keep "/" itself.
  while [[ "$path" == */ && "$path" != "/" ]]; do
    path="${path%/}"
  done
  echo "$path"
}

# Resolve a path to its physical form (symlinks resolved via cd + pwd -P)
# when it exists on disk, otherwise return it unchanged. Path comparisons that
# mix a logical prefix with a physical one must canonicalize BOTH sides
# through this helper: on macOS $HOME is /var/folders/... while git resolves
# the same directory to /private/var/folders/... (issue #93). The generated
# pre-commit hook cannot call this either, so it embeds a mirror — keep the
# two in sync (see lib/generators/hooks.sh). Bash 3.2-safe: no declare -A,
# no mapfile.
physical_path() {
  local path="$1" resolved
  if resolved=$(cd "$path" 2>/dev/null && pwd -P); then
    printf '%s\n' "$resolved"
  else
    printf '%s\n' "$path"
  fi
}

# Validate email format (basic check)
validate_email() {
  local email="$1"
  [[ "$email" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]]
}

# Validate SSH alias (alphanumeric, dash, underscore)
validate_ssh_alias() {
  local alias="$1"
  [[ "$alias" =~ ^[a-zA-Z][a-zA-Z0-9_-]*$ ]]
}

# Validate account name/label (alphanumeric, dash, underscore)
validate_account_name() {
  local name="$1"
  [[ "$name" =~ ^[a-zA-Z][a-zA-Z0-9_-]*$ ]]
}

# Validate an SSH key path. Spaces are allowed (keys may live in
# "~/My Keys/"); the emit sites quote the path as a single shell word
# (GIT_SSH_COMMAND, shell_quote_word) or a quoted ssh_config token
# (ssh_config_quote_value). Rejected: control characters (newline, tab...)
# and the shell/ssh metacharacters ; $ ( ) ` & | < > " ' # — issue #98.
validate_key_path() {
  local path="$1"
  [[ -n "$path" ]] || return 1
  [[ "$path" =~ [[:cntrl:]] ]] && return 1
  local re="[\$\`;&|<>()\"'#]"
  [[ "$path" =~ $re ]] && return 1
  return 0
}

# Validate a value destined for a gitconfig file (git_name, git_email,
# includeIf paths). An unquoted gitconfig value is truncated at # / ; and
# " \ are escape sequences, so all of those — plus control characters —
# would break out of the value. Emit-side escaping (escape_gitconfig_value)
# is defense in depth on top of this check (issue #95).
validate_gitconfig_value() {
  local value="$1"
  [[ -n "$value" ]] || return 1
  [[ "$value" =~ [[:cntrl:]] ]] && return 1
  local re='["\\#;]'
  [[ "$value" =~ $re ]] && return 1
  return 0
}

# Validate a workspace path for the includeIf gitdir emit: the value lands
# inside a double-quoted gitconfig string, so reject quotes, backslashes
# and control characters (a newline would start a new directive) — issue #96.
validate_workspace_path() {
  local ws="$1"
  [[ -n "$ws" ]] || return 1
  [[ "$ws" =~ [[:cntrl:]] ]] && return 1
  local re='["\\]'
  [[ "$ws" =~ $re ]] && return 1
  return 0
}

# check_new_workspace_path <path> — can Git match this folder? If not, returns 1
# and sets WORKSPACE_PROBLEM and WORKSPACE_HINT. Git compares includeIf
# "gitdir:" as text with the absolute path of the repository, so another
# spelling of a path never matches, and a relative path matches every folder
# with that name. Only for a folder that is being added: load_state runs
# validate_workspace_path, and a saved configuration must still load.
check_new_workspace_path() {
  # shellcheck disable=SC2088  # ~ is stored as typed; expand_path expands it
  case "$1" in
    *//*|*/./*|*/.|*/../*|*/..)
      WORKSPACE_PROBLEM="Workspace '$1' contains '//', '/.' or '/..'"
      WORKSPACE_HINT="give the plain path of the folder"
      return 1
      ;;
    /*|"~"|"~/"*) return 0 ;;
  esac
  WORKSPACE_PROBLEM="Workspace '$1' is not an absolute path"
  WORKSPACE_HINT="start it with / or ~/"
  return 1
}

# Escape a value for emission inside a gitconfig file: backslash, double
# quote and control characters become their gitconfig escape sequences.
# Identity for values that already pass validate_gitconfig_value.
escape_gitconfig_value() {
  local v="$1"
  v="${v//\\/\\\\}"
  v="${v//\"/\\\"}"
  v="${v//$'\n'/\\n}"
  v="${v//$'\r'/\\r}"
  v="${v//$'\t'/\\t}"
  printf '%s' "$v"
}

# Quote a value for ssh_config: safe tokens are emitted raw (keeps the
# config greppable); anything else is double-quoted with \ and " escaped,
# which ssh_config parses as a single token (issue #97).
ssh_config_quote_value() {
  local v="$1"
  if [[ "$v" =~ ^[A-Za-z0-9_./~@+:=,-]+$ ]]; then
    printf '%s' "$v"
  else
    v="${v//\\/\\\\}"
    v="${v//\"/\\\"}"
    printf '"%s"' "$v"
  fi
}

# Quote a value as a single shell word (for GIT_SSH_COMMAND): wrap in
# single quotes, escaping embedded single quotes as '\'' (issue #98).
# Written as a split loop instead of ${v//\'/...} because Bash 3.2
# (macOS) misparses backslash-quote sequences in the replacement word.
shell_quote_word() {
  local v="$1"
  local q="'"
  local out=""
  local rest="$v"
  while [[ "$rest" == *"$q"* ]]; do
    out+="${rest%%"$q"*}'\\''"
    rest="${rest#*"$q"}"
  done
  out+="$rest"
  printf "'%s'" "$out"
}

# prompt_line <variable> <prompt> — read one answer into the named variable.
# Returns 2 when the input has ended, so a prompt loop can stop instead of
# reading empty answers forever (issue #226). A last line without a newline is
# still an answer: read fails on it but fills the variable.
prompt_line() {
  local _prompt_answer=""

  if ! read -rp "$2" _prompt_answer && [[ -z "$_prompt_answer" ]]; then
    # Ctrl+D leaves the cursor behind the prompt.
    if [[ -t 0 ]]; then echo >&2; fi
    return 2
  fi
  printf -v "$1" '%s' "$_prompt_answer"
}

# Check if jq is available
require_jq() {
  if ! command -v jq &>/dev/null; then
    die "jq is required but not installed. Install with: brew install jq (macOS) or apt install jq (Linux)"
  fi
}

# Generate a safe ID from label
generate_id() {
  local label="$1"
  echo "$label" | tr '[:upper:]' '[:lower:]' | tr ' ' '-' | tr -cd 'a-z0-9-'
}

# Cap backup growth (F-PERF-005, issue #125): keep only the newest
# GAS_BACKUP_KEEP timestamped backup dirs (default 10). Timestamp names
# (YYYYMMDD_HHMMSS) sort chronologically; only entries matching that format
# are candidates, so anything else under $BACKUP_DIR is left untouched.
# Always returns 0: pruning never fails the caller.
prune_backups() {
  local keep="${GAS_BACKUP_KEEP:-10}"
  case "$keep" in
    ''|*[!0-9]*) return 0 ;;
  esac
  [[ -d "$BACKUP_DIR" ]] || return 0

  local path name count=0
  # Newest first: timestamp names (YYYYMMDD_HHMMSS) sort chronologically.
  # Only directories matching that exact format are candidates — anything
  # else under $BACKUP_DIR is left untouched.
  printf '%s\n' "$BACKUP_DIR"/* 2>/dev/null | sort -r | while IFS= read -r path; do
    name="${path##*/}"
    case "$name" in
      [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]_[0-9][0-9][0-9][0-9][0-9][0-9]) ;;
      *) continue ;;
    esac
    [[ -d "$path" ]] || continue
    count=$((count + 1))
    if (( count > keep )); then
      rm -rf "${path:?}" 2>/dev/null
    fi
  done
  return 0
}

# Create backup with timestamp
create_backup() {
  local source="$1"
  local backup_name="$2"
  local timestamp
  timestamp=$(date +%Y%m%d_%H%M%S)
  local backup_path="$BACKUP_DIR/$timestamp"

  mkdir -p "$backup_path"
  # Backups hold identity config (gitconfig, ssh config) — owner-only.
  chmod 700 "$CONFIG_DIR" "$BACKUP_DIR" "$backup_path"

  if [[ -f "$source" ]]; then
    cp "$source" "$backup_path/$backup_name"
    chmod 600 "$backup_path/$backup_name"
    log_info "Backed up $source to $backup_path/$backup_name"
  fi

  # Cap backup growth (F-PERF-005, issue #125).
  prune_backups
}

# Remove legacy world-readable backup copies beside the configs (issue #160).
# Pre-#159 versions took their pre-remove safety copy with a raw
# cp "$CFG" "$CFG.bak" next to the original, inheriting the default umask
# (typically 0644) and writing outside BACKUP_DIR, so prune_backups never
# rotated those copies and upgraded machines keep them indefinitely. Only
# the two exact legacy paths are candidates — a directory or any other .bak
# file is left untouched. Always returns 0: cleanup never fails the caller.
cleanup_legacy_config_backups() {
  local legacy
  for legacy in "$GIT_CONFIG.bak" "$SSH_CONFIG.bak"; do
    [[ -f "$legacy" ]] || continue
    if [[ "${GAS_DRY_RUN:-false}" == "true" ]]; then
      log_info "[dry-run] Would remove legacy world-readable backup copy: $legacy"
      continue
    fi
    if rm -f "$legacy" 2>/dev/null; then
      log_info "Removed legacy world-readable backup copy: $legacy"
    fi
  done
  return 0
}

# file_has_content <file> <content> — is <content> what the file holds already?
# Trailing newlines do not count: the content comes from a $(...) capture.
file_has_content() {
  [[ -f "$1" && "$(cat "$1")" == "$2" ]]
}

# preview_block <text> — the lines a dry run would write, indented under the
# "[dry-run] Would ..." line that names the file (issue #227).
preview_block() {
  local line
  while IFS= read -r line; do
    printf '    %s\n' "$(style_escape "$line")"
  done <<< "$1"
}

# preview_managed_block <file> <new_block> — the dry-run side of
# atomic_write_managed_block. Only the block is compared: git writes its own
# settings after it, so its position in the file changes without a gas change.
preview_managed_block() {
  local file="$1" new_block="$2" old_block=""
  if [[ -f "$file" ]]; then
    old_block=$(sed -n "/$MARKER_START/,/$MARKER_END/p" "$file")
  fi
  if [[ "$old_block" == "$new_block" ]]; then
    log_info "[dry-run] No change to the managed block in $file"
    return 0
  fi
  if [[ -n "$old_block" ]]; then
    log_info "[dry-run] Would replace the managed block in $file with:"
  else
    log_info "[dry-run] Would add this managed block to $file:"
  fi
  preview_block "$new_block"
}

# Resolve a file path through its symlink chain to the final target, so a
# write "through" a symlinked dotfile lands on the target and never replaces
# the link itself. Bash 3.2/macOS portable: no readlink -f. A path that is
# not a symlink (or does not exist) is returned unchanged; relative link
# targets resolve against the link's own directory; a symlink loop fails
# rather than writing through a cycle. Issue #106 (F-BUG-010).
resolve_file_target() {
  local path="$1" link dir
  local hops=0
  while [[ -L "$path" ]]; do
    hops=$((hops + 1))
    if (( hops > 40 )); then
      return 1
    fi
    link=$(readlink "$path") || return 1
    case "$link" in
      /*) path="$link" ;;
      *) dir=$(dirname "$path"); path="$dir/$link" ;;
    esac
  done
  printf '%s\n' "$path"
}

# Atomically replace the managed block in <file> with <new_block> (an empty
# <new_block> removes the block without installing a replacement). The full
# new content — the existing content minus the managed block, then the new
# block — is composed in a unique temp file in the SAME directory as the
# resolved target, chmod 600, and renamed once over the target, so a reader
# always sees either the complete old file or the complete new one and an
# interrupted rewrite leaves the previous managed block intact. Symlinked
# dotfiles are written through: the link itself is never replaced. Any
# failure before the rename removes the temp file, leaves the original
# untouched, and returns non-zero. Issue #106 (F-BUG-010).
atomic_write_managed_block() {
  local file="$1" new_block="$2"
  local target tmp dir

  target=$(resolve_file_target "$file") || {
    log_error "Could not resolve $file (symlink loop?) — leaving it untouched."
    return 1
  }
  dir=$(dirname "$target")

  tmp=$(mktemp "$dir/.gas-managed.XXXXXX") || {
    log_error "Could not create a temp file in $dir — leaving $file untouched."
    return 1
  }

  # Compose: the existing content without the managed block, then the new one.
  if [[ -f "$target" ]]; then
    if ! sed "/$MARKER_START/,/$MARKER_END/d" "$target" > "$tmp"; then
      rm -f "$tmp"
      log_error "Could not read $target — leaving $file untouched."
      return 1
    fi
  fi
  if [[ -n "$new_block" ]]; then
    if ! printf '%s\n' "$new_block" >> "$tmp"; then
      rm -f "$tmp"
      log_error "Could not compose the new managed block — leaving $file untouched."
      return 1
    fi
  fi
  if ! chmod 600 "$tmp"; then
    rm -f "$tmp"
    log_error "Could not set permissions on the temp file — leaving $file untouched."
    return 1
  fi
  # The single atomic step: a same-directory rename over the resolved target.
  if ! mv -f "$tmp" "$target"; then
    rm -f "$tmp"
    log_error "Could not rename the temp file over $target — leaving $file untouched."
    return 1
  fi
  return 0
}
