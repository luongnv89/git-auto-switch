#!/usr/bin/env bash
# Help and version display

show_version() {
  echo "git-auto-switch version $GAS_VERSION"
}

# _help_init — caches the width and the accent codes for one help page, so
# _help_row does not probe them again for every row.
_help_init() {
  local sample
  GAS_HELP_WIDTH="$(style_width)"
  sample="$(style_paint 1 accent "|")"
  GAS_HELP_ACCENT="${sample%%|*}"
  GAS_HELP_RESET="${sample#*|}"
}

_help_title() {
  style_paint 1 title "$1"
  echo
}

# _help_row <column> <term> [text] — prints "  <term>  <text>" with the text
# starting at <column>, wrapped to the width with later lines indented to the
# same column. The term is in the accent role; an empty term makes a plain
# paragraph. Words are measured before painting, and one that is longer than
# the line (a path, a URL) is never broken.
_help_row() {
  local column="$1" term="$2" text="${3:-}"
  local out="" used=0 i=0 gap=2 count word
  local terms=() words=()
  # A narrow terminal has no room for a text column: indent by 4 instead.
  if (( GAS_HELP_WIDTH - column < 24 && column > 4 )); then
    column=4
  fi
  # read splits on blanks without expanding globs such as [id].
  read -ra terms <<< "$term"
  read -ra words <<< "$term $text"
  count=${#terms[@]}
  for word in "${words[@]}"; do
    if (( i > 0 )); then
      gap=1
    fi
    if (( i > 0 && i == count )); then
      gap=$(( column - used > 2 ? column - used : 2 ))
    fi
    if (( i > 0 && used + gap + ${#word} > GAS_HELP_WIDTH )); then
      # Never leave the color on across a line break inside the term.
      if (( i < count )); then
        out+="$GAS_HELP_RESET"
      fi
      out+=$'\n'
      used=0
      gap="$column"
    fi
    printf -v out '%s%*s' "$out" "$gap" ""
    if (( i < count && used == 0 )); then
      out+="$GAS_HELP_ACCENT"
    fi
    out+="$word"
    used=$(( used + gap + ${#word} ))
    i=$(( i + 1 ))
    if (( i == count )); then
      out+="$GAS_HELP_RESET"
    fi
  done
  printf '%s\n' "$out"
}

show_help() {
  local c=20
  _help_init
  _help_row 2 "" "git-auto-switch - Manage multiple GitHub accounts with automatic identity switching"
  echo
  _help_title "USAGE:"
  _help_row 4 "git-auto-switch [--no-color] <command> [options]"
  _help_row 4 "gas [--no-color] <command> [options]"
  _help_row 4 "gas help <command>"
  echo
  _help_title "GLOBAL OPTIONS:"
  _help_row "$c" "--no-color" "Never write color escape codes (same as NO_COLOR=1). Color is also off when output is piped or TERM=dumb; FORCE_COLOR=1 turns it on anyway, NO_COLOR wins over it."
  echo
  _help_title "COMMANDS:"
  _help_row "$c" "init" "Initialize configuration (first-time setup)"
  _help_row "$c" "add" "Add a new account"
  _help_row "$c" "update <id|alias>" "Change an account: rename it, add or remove a workspace, set its Git identity. Options: --name, --git-name, --git-email, --add-workspace, --remove-workspace (each takes a value)"
  _help_row "$c" "remove [id]" "Remove an account (interactive if no ID provided)"
  _help_row "$c" "list" "List all configured accounts (--json for scripts)"
  _help_row "$c" "apply [id|alias]" "Apply configuration to system (no id) or a single account to the current repository (id or ssh_alias given). Options: --yes, --no-prompt (never pause for confirmation), --no-passphrase (allow generating unencrypted SSH keys; default prompts for a key passphrase; an empty answer asks to confirm an unencrypted key), --dry-run (preview the changes without writing them)"
  _help_row "$c" "validate" "Validate configuration and check for issues. Options: --check-ssh (run SSH tests without prompting), --yes (assume yes), --no-prompt (skip optional checks), --json (for scripts)"
  _help_row "$c" "audit" "Audit repositories for identity mismatches (--fix to auto-fix, --json for scripts)"
  _help_row "$c" "current" "Show current active account for this directory (--json for scripts)"
  _help_row "$c" "completion <shell>" "Print a completion script for bash, zsh or fish"
  _help_row "$c" "help [command]" "Show this help message, or the help of one command"
  _help_row "$c" "version" "Show version information"
  echo
  _help_title "EXAMPLES:"
  c=26
  _help_row "$c" "gas init" "First-time setup"
  _help_row "$c" "gas add" "Add a new account"
  _help_row "$c" "gas update work --add-workspace ~/clients" "Add a workspace to an account"
  _help_row "$c" "gas remove personal" "Remove an account"
  _help_row "$c" "gas list" "List all accounts"
  _help_row "$c" "gas apply" "Apply configuration after changes (system-wide)"
  _help_row "$c" "gas apply --dry-run" "Preview the changes without writing them"
  _help_row "$c" "gas apply gh-work" "Apply a specific account to the current repository only (the account id or its ssh_alias)"
  _help_row "$c" "gas validate" "Check for issues"
  _help_row "$c" "gas audit" "Audit repositories"
  _help_row "$c" "gas audit --fix" "Audit and fix issues"
  _help_row "$c" "gas current" "Show current active account"
  echo
  _help_title "CONFIG FILE:"
  # Printed whole, not as a row: a path may hold spaces.
  printf '  %s\n' "$(style_escape "$CONFIG_FILE")"
  echo
  _help_title "DOCUMENTATION:"
  _help_row 4 "" "https://github.com/luongnv89/git-auto-switch"
}

# _help_command_head <usage> <description> — the top of a command's help page.
_help_command_head() {
  _help_title "USAGE:"
  _help_row 4 "$1"
  echo
  _help_row 2 "" "$2"
  echo
  _help_title "OPTIONS:"
}

# show_command_help <command> — the page behind both `gas <command> --help`
# and `gas help <command>`. Takes the command name, not an alias. The options
# listed here must match the ones parse_flags accepts.
show_command_help() {
  local cmd="$1" alias="" c=20
  _help_init
  case "$cmd" in
    init)
      _help_command_head "gas init" "First-time setup: an interactive wizard that creates the configuration, adds your first account and offers to apply it. Asks before it overwrites an existing configuration."
      ;;
    add)
      _help_command_head "gas add" "Add one or more accounts with an interactive wizard, and apply the configuration after each one."
      ;;
    update)
      c=31
      _help_command_head "gas update <id|alias> [options]" "Change the given settings of an account and apply the configuration. The other settings stay as they are, and no folder, repository or SSH key is moved or deleted."
      _help_row "$c" "--name <name>" "Rename the account. Its id becomes the name in lowercase, without underscores; the SSH alias stays"
      _help_row "$c" "--git-name <name>" "Set the Git user.name"
      _help_row "$c" "--git-email <email>" "Set the Git user.email"
      _help_row "$c" "--add-workspace <folder>" "Add a workspace: an absolute path or one that starts with ~/. Can be repeated"
      _help_row "$c" "--remove-workspace <folder>" "Remove a workspace, but not the last one. Can be repeated"
      ;;
    remove)
      _help_command_head "gas remove [id]" "Remove an account and its ~/.gitconfig-<id> file, after a confirmation. Without an id, choose the account from a menu."
      ;;
    list)
      alias="ls"
      _help_command_head "gas list [--json]" "List every configured account with its Git identity, SSH alias and workspaces. Piped output is one tab-separated record per account: id, name, git name, git email, SSH alias, comma-joined workspaces."
      _help_row "$c" "--json" "Print one JSON document: {accounts: [...]}"
      ;;
    apply)
      _help_command_head "gas apply [id|alias] [options]" "Without an argument, create missing SSH keys and write the SSH config, Git config, pre-commit hook and repository remotes for every account. With an account id or SSH alias, apply that account to the current repository only."
      _help_row "$c" "-y, --yes" "Never pause for confirmation"
      _help_row "$c" "--no-prompt" "Same as --yes"
      _help_row "$c" "--no-passphrase" "Allow generating an unencrypted SSH key (by default, gas asks for a passphrase)"
      _help_row "$c" "--dry-run" "Preview every change to the SSH config, Git config, hooks and remotes, or with an id or alias to that repository, without writing anything"
      ;;
    validate)
      alias="check"
      _help_command_head "gas validate [options]" "Check the configuration, SSH keys, SSH and Git config entries, workspaces and the pre-commit hook. Exits 1 when it finds errors; warnings do not count. Piped output is one tab-separated record per check: section, status, check, detail."
      _help_row "$c" "--check-ssh" "Test the SSH connection of each account without asking"
      _help_row "$c" "-y, --yes" "Answer yes to optional questions (runs the SSH tests)"
      _help_row "$c" "--no-prompt" "Never ask; skip the optional SSH tests"
      _help_row "$c" "--json" "Print one JSON document: {checks: [...], errors, warnings}. Never asks, like --no-prompt"
      ;;
    audit)
      _help_command_head "gas audit [--fix] [--json]" "Check every repository in your workspaces for a Git email or origin remote that does not match its account. Exits 1 when it finds issues, also when --fix repaired them, or when it cannot audit a repository. Piped output is one tab-separated record per repository: account id, path, status, detail. Progress goes to stderr."
      _help_row "$c" "-f, --fix" "Remove the wrong local email and rewrite the remote to the account's SSH alias"
      _help_row "$c" "--json" "Print one JSON document: {repos: [...], summary: {total, issues, failed, fixed}}"
      ;;
    current)
      alias="whoami"
      _help_command_head "gas current [--json]" "Show which account is active in the current directory, and whether the repository's email and origin remote match it. Piped output is one tab-separated 'field value' line per field. Exits 1 outside every workspace."
      _help_row "$c" "--json" "Print one JSON document: {directory, account, global, issues}"
      ;;
    completion)
      _help_command_head "gas completion <bash|zsh|fish>" "Print a script that completes commands, options and account ids in your shell. Needs no configuration; account ids appear once there is one and jq is installed."
      ;;
    version)
      alias="--version, -v"
      _help_command_head "gas version" "Show the version of git-auto-switch."
      ;;
    help)
      alias="--help, -h"
      _help_command_head "gas help [command]" "Show the list of commands, or the help of one command (same as gas <command> --help)."
      ;;
  esac
  _help_row "$c" "-h, --help" "Show this help"
  if [[ -n "$alias" ]]; then
    echo
    _help_title "ALIASES:"
    _help_row 4 "gas ${alias//, /, gas }"
  fi
  if [[ "$cmd" == "completion" ]]; then
    echo
    _help_title "SETUP:"
    # shellcheck disable=SC2016  # printed for the user to copy
    {
      _help_row 8 "bash" 'Add to ~/.bashrc: eval "$(gas completion bash)"'
      _help_row 8 "zsh" 'Add to ~/.zshrc, after compinit: eval "$(gas completion zsh)"'
      _help_row 8 "fish" 'Add to ~/.config/fish/config.fish: gas completion fish | source'
    }
  fi
  echo
  _help_title "GLOBAL OPTIONS:"
  _help_row 4 "gas --no-color $cmd" "Run without color (the option goes before the command)"
}
